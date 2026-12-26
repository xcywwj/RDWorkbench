import Foundation
import Network
import Security

// MARK: - 邮件网络层
//
// 职责：基于 Network.framework 的 TCP/TLS 长连接，提供按行读（IMAP/SMTP 都是文本协议）
//       与定长读（IMAP 字面量 {n}）；MailWire 放引号转义与正则小工具。
// 位置：Service/Mail 最底层，被 MailIMAP / MailSMTP 复用。
// 注意：只支持隐式 TLS（993 / 465）与明文；STARTTLS 需要连接中途升级，NWConnection 不支持，UI 里已限制；
//       所有网络等待都要套 mailAwait 超时——Network 的回调取消不掉，不设超时会把整轮同步挂死。
//
// 设计取舍：构建链只用系统框架（swiftc 直编、无第三方依赖），所以手写文本协议而不是引库。

enum MailNetError: LocalizedError {
    case badHost(String)
    case connect(String)
    case closed
    case timeout
    case protocolError(String)
    case auth(String)
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .badHost(let h): return "服务器地址无效：\(h)"
        case .connect(let m): return "连接失败：\(m)"
        case .closed: return "服务器已断开连接"
        case .timeout: return "连接超时，请检查网络或端口/SSL 设置"
        case .protocolError(let m): return m
        case .auth(let m): return "认证失败：\(m)"
        case .rejected(let m): return m
        }
    }
}

/// 超时包装（不能用 TaskGroup：Network 的回调取消不了，group 会等它到天荒地老）
func mailAwait<T>(_ seconds: Double,
                  _ start: (@escaping (Result<T, Error>) -> Void) -> Void) async throws -> T {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
        let lock = NSLock()
        var settled = false
        func finish(_ result: Result<T, Error>) {
            lock.lock()
            let already = settled
            settled = true
            lock.unlock()
            guard !already else { return }
            cont.resume(with: result)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + max(0.5, seconds)) {
            finish(.failure(MailNetError.timeout))
        }
        start { finish($0) }
    }
}

final class MailChannel {
    private let conn: NWConnection
    private let queue = DispatchQueue(label: "rd.mail.channel")
    private var buffer = Data()
    private var closed = false
    let host: String
    let port: UInt16
    let useTLS: Bool

    init(host: String, port: UInt16, useTLS: Bool) throws {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty else { throw MailNetError.badHost(host) }
        guard let p = NWEndpoint.Port(rawValue: port) else { throw MailNetError.badHost("\(host):\(port)") }
        self.host = h
        self.port = port
        self.useTLS = useTLS

        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 15
        tcp.noDelay = true
        var params: NWParameters
        if useTLS {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
            sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, h)
            params = NWParameters(tls: tls, tcp: tcp)
        } else {
            params = NWParameters(tls: nil, tcp: tcp)
        }
        conn = NWConnection(host: NWEndpoint.Host(h), port: p, using: params)
    }

    func start(timeout: TimeInterval = 20) async throws {
        if closed { throw MailNetError.closed }
        try await mailAwait(timeout) { (done: @escaping (Result<Void, Error>) -> Void) in
            self.conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    done(.success(()))
                case .failed(let err):
                    done(.failure(MailNetError.connect(err.localizedDescription)))
                case .waiting(let err):
                    done(.failure(MailNetError.connect(err.localizedDescription)))
                case .cancelled:
                    done(.failure(MailNetError.closed))
                default:
                    break
                }
            }
            self.conn.start(queue: self.queue)
        }
    }

    func sendLine(_ line: String) async throws {
        try await sendRaw(Data((line + "\r\n").utf8))
    }

    func sendRaw(_ data: Data) async throws {
        if closed { throw MailNetError.closed }
        try await mailAwait(30) { (done: @escaping (Result<Void, Error>) -> Void) in
            self.conn.send(content: data, completion: .contentProcessed { err in
                if let err {
                    done(.failure(MailNetError.connect(err.localizedDescription)))
                } else {
                    done(.success(()))
                }
            })
        }
    }

    private func fill() async throws {
        let chunk: Data = try await mailAwait(45) { (done: @escaping (Result<Data, Error>) -> Void) in
            self.conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, err in
                if let err {
                    done(.failure(MailNetError.connect(err.localizedDescription)))
                    return
                }
                if let data, !data.isEmpty {
                    done(.success(data))
                    return
                }
                // 没有数据了：无论是对端正常关闭还是读空，对上层都是「连接已断」，交给调用方提示重试
                done(.failure(MailNetError.closed))
            }
        }
        buffer.append(chunk)
    }

    /// 读一行（去掉 CRLF）
    func readLine() async throws -> String {
        while true {
            if let idx = buffer.firstIndex(of: 0x0A) {
                let slice = buffer[buffer.startIndex...idx]
                buffer.removeSubrange(buffer.startIndex...idx)
                var s = String(decoding: slice, as: UTF8.self)
                s = s.replacingOccurrences(of: "\r", with: "")
                s = s.replacingOccurrences(of: "\n", with: "")
                return s
            }
            try await fill()
        }
    }

    /// 读定长字节（IMAP 字面量）
    func readExactly(_ count: Int) async throws -> Data {
        while buffer.count < count {
            try await fill()
        }
        let out = Data(buffer.prefix(count))
        buffer.removeFirst(count)
        return out
    }

    func close() {
        guard !closed else { return }
        closed = true
        conn.cancel()
    }

    deinit { conn.cancel() }
}

// MARK: - 小工具

enum MailWire {
    /// IMAP 参数需要引号包裹并转义
    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func literalLength(_ line: String) -> Int? {
        guard line.hasSuffix("}"), let open = line.lastIndex(of: "{") else { return nil }
        let num = line[line.index(after: open)..<line.index(before: line.endIndex)]
        return Int(num)
    }

    static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var out: [String] = []
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            out.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return out
    }
}
