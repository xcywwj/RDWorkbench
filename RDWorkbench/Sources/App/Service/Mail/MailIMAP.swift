import Foundation

// MARK: - IMAP 客户端（最小可用集）
//
// 职责：连接 / 登录 / SELECT INBOX / 按序号或 UID 拉取原文，只做收信，不写回服务端状态。
// 位置：Service/Mail 协议实现层，被 MailService.sync 调用；网络读写都走 MailChannel（MailNet.swift）。
// 注意：QQ/163/126 必须在 LOGIN 后发 ID 命令，否则 SELECT 会被判 Unsafe Login；
//       拉信用 BODY.PEEK[]，换成 BODY[] 会把服务端未读状态改掉，属于行为变更。
//
// 流程：连接 → 读 greeting → LOGIN → ID → SELECT INBOX → FETCH 最近 N 封 → LOGOUT

struct IMAPFetched {
    var uid: String
    var internalDate: String
    var raw: Data
    var seen: Bool = false       // 服务端 FLAGS 含 \Seen
}

/// FETCH 响应解析器（独立出来便于离线自检：字面量 + 结束括号的处理最容易出错）
struct IMAPFetchDecoder {
    private(set) var results: [IMAPFetched] = []
    private var open = false
    private var uid = ""
    private var date = ""
    private var seen = false
    private var raw = Data()

    /// 喂一行；返回非 nil 表示后面跟这么多字节的字面量，需要先读出来再继续
    mutating func feed(_ line: String) -> Int? {
        let upper = line.uppercased()
        if line.hasPrefix("* ") && upper.contains(" FETCH ") {
            finish()
            open = true
            uid = MailWire.firstMatch("UID (\\d+)", in: line).flatMap { $0.count >= 2 ? $0[1] : nil } ?? ""
            date = MailWire.firstMatch("INTERNALDATE \"([^\"]+)\"", in: line).flatMap { $0.count >= 2 ? $0[1] : nil } ?? ""
            let flags = MailWire.firstMatch("FLAGS \\(([^)]*)\\)", in: line).flatMap { $0.count >= 2 ? $0[1] : nil } ?? ""
            seen = flags.lowercased().contains("\\seen")
        }
        if open, let len = MailWire.literalLength(line) {
            return len
        }
        // 字面量后有的服务器把结束括号单独成行、有的并进同一段；见到右括号就收尾，避免下一条响应被吞
        if open, line.contains(")") {
            finish()
        }
        return nil
    }

    mutating func appendLiteral(_ data: Data) {
        raw.append(data)
    }

    mutating func flush() { finish() }

    private mutating func finish() {
        guard open else { return }
        results.append(IMAPFetched(uid: uid, internalDate: date, raw: raw, seen: seen))
        open = false
        uid = ""
        date = ""
        seen = false
        raw = Data()
    }
}

final class IMAPClient {
    private let channel: MailChannel
    private var tagSeq = 0

    init(host: String, port: UInt16, useTLS: Bool) throws {
        channel = try MailChannel(host: host, port: port, useTLS: useTLS)
    }

    func close() { channel.close() }

    // MARK: 基础命令

    private func nextTag() -> String {
        tagSeq += 1
        return "A\(tagSeq)"
    }

    /// 发送命令，收集响应行直到 tagged 结束行
    @discardableResult
    private func command(_ text: String, allowFail: Bool = false) async throws -> [String] {
        let tag = nextTag()
        try await channel.sendLine("\(tag) \(text)")
        var lines: [String] = []
        while true {
            let line = try await channel.readLine()
            if line.hasPrefix(tag + " ") {
                let ok = line.uppercased().contains(" OK")
                if ok || allowFail { return lines }
                throw MailNetError.protocolError("\(text.prefix(24)) 被拒绝：\(line)")
            }
            lines.append(line)
        }
    }

    // MARK: 连接与登录

    func connect() async throws {
        try await channel.start()
        let greeting = try await channel.readLine()
        let up = greeting.uppercased()
        guard up.hasPrefix("* OK") || up.hasPrefix("* PREAUTH") else {
            throw MailNetError.protocolError("IMAP 握手失败：\(greeting)")
        }
    }

    func login(user: String, pass: String) async throws {
        do {
            try await command("LOGIN \(MailWire.quoted(user)) \(MailWire.quoted(pass))")
        } catch let e as MailNetError {
            if case .protocolError(let m) = e {
                let low = m.lowercased()
                if low.contains("auth") || low.contains("login") || low.contains("password") || low.contains("fail") {
                    // 阿里/企业邮不一定用授权码，这里只说「服务器拒绝」，具体怎么修由上层按服务商给建议
                    throw MailNetError.auth("服务器拒绝了登录（\(user)）")
                }
            }
            throw e
        }
        // 网易/QQ 需要客户端 ID，否则 SELECT 会被判为不安全登录
        _ = try? await command("ID (\"name\" \"RDWorkbench\" \"version\" \"1.0\" \"vendor\" \"rd.local\" \"support-email\" \"rd@local\")", allowFail: true)
    }

    /// 选中收件箱，返回邮件总数
    func selectInbox() async throws -> Int {
        let lines = try await command("SELECT \"INBOX\"")
        for line in lines {
            if let m = MailWire.firstMatch("^\\* (\\d+) EXISTS", in: line), m.count >= 2, let n = Int(m[1]) {
                return n
            }
        }
        if lines.contains(where: { $0.uppercased().contains("UNSAFE LOGIN") }) {
            throw MailNetError.auth("服务器判定为不安全登录：请先在邮箱网页端开启 IMAP 服务，并确认用的是授权码 / 客户端安全密码")
        }
        return 0
    }

    // MARK: 拉取

    /// 拉取最近 limit 封（按序号区间），返回原文。limit<=0 表示拉全部
    func fetchRecent(limit: Int) async throws -> [IMAPFetched] {
        let total = try await selectInbox()
        guard total > 0 else { return [] }
        let lower = limit <= 0 ? 1 : max(1, total - max(1, limit) + 1)
        let range = "\(lower):\(total)"

        let tag = nextTag()
        try await channel.sendLine("\(tag) FETCH \(range) (UID FLAGS INTERNALDATE BODY.PEEK[])")

        var decoder = IMAPFetchDecoder()
        while true {
            let line = try await channel.readLine()
            if line.hasPrefix(tag + " ") {
                decoder.flush()
                guard line.uppercased().contains(" OK") else {
                    throw MailNetError.protocolError("拉取邮件失败：\(line)")
                }
                break
            }
            if let len = decoder.feed(line) {
                decoder.appendLiteral(try await channel.readExactly(len))
            }
        }
        return decoder.results
    }

    /// 增量拉取：UID 大于 sinceUID 的所有邮件（首次同步后每次只拉新邮件）
    func fetchSince(uid sinceUID: String) async throws -> [IMAPFetched] {
        _ = try await selectInbox()
        let base = max(1, (Int(sinceUID) ?? 0) + 1)
        let tag = nextTag()
        try await channel.sendLine("\(tag) UID FETCH \(base):* (UID FLAGS INTERNALDATE BODY.PEEK[])")

        var decoder = IMAPFetchDecoder()
        while true {
            let line = try await channel.readLine()
            if line.hasPrefix(tag + " ") {
                decoder.flush()
                guard line.uppercased().contains(" OK") else {
                    throw MailNetError.protocolError("增量拉取失败：\(line)")
                }
                break
            }
            if let len = decoder.feed(line) {
                decoder.appendLiteral(try await channel.readExactly(len))
            }
        }
        return decoder.results
    }

    func logout() async {
        _ = try? await command("LOGOUT", allowFail: true)
        channel.close()
    }
}
