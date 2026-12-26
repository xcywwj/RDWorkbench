import Foundation

// MARK: - SMTP 客户端
//
// 职责：EHLO 握手、AUTH LOGIN / PLAIN 登录、MAIL FROM / RCPT TO / DATA 发信；SMTPMessage 拼 RFC 5322 原文。
// 位置：Service/Mail 协议实现层，被 MailService.send / MailService.test 调用。
// 注意：只支持隐式 TLS（465，QQ/163/126 都用这个）与明文；STARTTLS（587）需要连接中途升级，
//       NWConnection 做不到，所以 UI 上限定：SSL 关掉就按明文发（仅内网自建服务器用）。

final class SMTPClient {
    private let channel: MailChannel
    private let host: String
    private(set) var supportsAuthLogin = true
    private(set) var supportsAuthPlain = true

    init(host: String, port: UInt16, useTLS: Bool) throws {
        self.host = host
        channel = try MailChannel(host: host, port: port, useTLS: useTLS)
    }

    func close() { channel.close() }

    // MARK: 响应读取

    /// 调试开关：自检时打印完整协议往返
    static var debug = false

    private func readReply() async throws -> (code: Int, lines: [String]) {
        var lines: [String] = []
        while true {
            let line = try await channel.readLine()
            if SMTPClient.debug { print("SMTP <- \(line)") }
            lines.append(line)
            // 多行响应用「code-」续行，只有「code␣」才是最后一行；不按这个判断会把 EHLO 能力列表读丢
            guard line.count >= 3, let code = Int(line.prefix(3)) else { continue }
            let rest = line.dropFirst(3)
            if rest.isEmpty || rest.first != "-" { return (code, lines) }
        }
    }

    private func expect(_ codes: Set<Int>, _ step: String) async throws -> [String] {
        let (code, lines) = try await readReply()
        guard codes.contains(code) else {
            throw MailNetError.rejected("\(step) 失败（\(code)）：\(lines.last ?? "")")
        }
        return lines
    }

    private func send(_ line: String) async throws {
        if SMTPClient.debug { print("SMTP -> \(line)") }
        try await channel.sendLine(line)
    }

    // MARK: 建立与握手

    private func handshake() async throws {
        try await channel.start()
        _ = try await expect([220], "连接 \(host)")
        try await send("EHLO rd.local")
        let lines = try await expect([250], "EHLO")
        let caps = lines.joined(separator: " ").uppercased()
        supportsAuthLogin = caps.contains("LOGIN")
        supportsAuthPlain = caps.contains("PLAIN")
    }

    // MARK: 登录

    /// 只验证账号密码，不发信（连接自检用）
    func verifyLogin(user: String, pass: String) async throws {
        try await handshake()
        try await auth(user: user, pass: pass)
        try? await send("QUIT")
        channel.close()
    }

    private func auth(user: String, pass: String) async throws {
        // 优先 AUTH LOGIN（QQ/163/126 全支持）；只有在服务器不认这个机制时才退回 PLAIN
        if supportsAuthLogin {
            do {
                try await authLogin(user: user, pass: pass)
                return
            } catch let e as MailNetError {
                if case .auth = e { throw e }
                if case .rejected = e, supportsAuthPlain {
                    // 换机制再试
                } else {
                    throw e
                }
            }
        }
        guard supportsAuthPlain else {
            throw MailNetError.auth("服务器未提供可用的认证方式，请检查端口 / SSL 设置")
        }
        let token = Data(("\u{0}" + user + "\u{0}" + pass).utf8).base64EncodedString()
        try await send("AUTH PLAIN \(token)")
        let (code, lines) = try await readReply()
        if code == 235 { return }
        throw MailNetError.auth("服务器拒绝了 SMTP 登录（\(code) \(lines.last ?? "")）")
    }

    private func authLogin(user: String, pass: String) async throws {
        try await send("AUTH LOGIN")
        _ = try await expect([334], "AUTH LOGIN")
        try await send(Data(user.utf8).base64EncodedString())
        _ = try await expect([334], "发送用户名")
        try await send(Data(pass.utf8).base64EncodedString())
        let (code, lines) = try await readReply()
        if code == 235 { return }
        let raw = lines.last ?? ""
        throw MailNetError.auth("服务器拒绝了 SMTP 登录（\(code)）\(raw.isEmpty ? "" : "：" + raw)")
    }

    // MARK: 发信

    func send(user: String, pass: String, fromName: String, fromAddr: String, to addresses: [String],
              subject: String, body: String) async throws {
        let recipients = addresses.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !recipients.isEmpty else { throw MailNetError.rejected("收件人为空") }
        // SMTP 命令是按行解析的：地址里混进 CR/LF 或尖括号可以拼出额外命令（注入）。
        // 地址来自草稿表单和 AI draft_email，发信前统一挡掉。
        let checked = recipients + [fromAddr]
        if let bad = checked.first(where: { $0.contains("\r") || $0.contains("\n") || $0.contains("<") || $0.contains(">") }) {
            throw MailNetError.rejected("地址含非法字符（换行/尖括号）：\(bad)")
        }

        try await handshake()
        try await auth(user: user, pass: pass)

        try await send("MAIL FROM:<\(fromAddr)>")
        _ = try await expect([250], "MAIL FROM")
        for r in recipients {
            try await send("RCPT TO:<\(r)>")
            let (code, lines) = try await readReply()
            guard code == 250 || code == 251 else {
                throw MailNetError.rejected("收件人 \(r) 被拒绝（\(code)）：\(lines.last ?? "")")
            }
        }
        try await send("DATA")
        _ = try await expect([354], "DATA")
        let message = SMTPMessage.build(fromName: fromName, fromAddr: fromAddr,
                                        to: recipients, subject: subject, body: body)
        try await channel.sendRaw(Data(message.utf8))
        _ = try await expect([250], "投递正文")
        try? await send("QUIT")
        channel.close()
    }

}

// MARK: - 生成符合 RFC 5322 的正文（Base64 正文，免点转义、免 8bit 问题）

enum SMTPMessage {
    static func build(fromName: String, fromAddr: String, to: [String], subject: String, body: String) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let date = df.string(from: Date())

        var lines: [String] = []
        if fromName.isEmpty {
            lines.append("From: \(fromAddr)")
        } else {
            lines.append("From: \(encodeWord(fromName)) <\(fromAddr)>")
        }
        lines.append("To: \(to.joined(separator: ", "))")
        lines.append("Subject: \(encodeWord(subject))")
        lines.append("Date: \(date)")
        lines.append("Message-ID: <\(UUID().uuidString)@\(fromAddr.components(separatedBy: "@").last ?? "local")>")
        lines.append("MIME-Version: 1.0")
        lines.append("Content-Type: text/plain; charset=UTF-8")
        lines.append("Content-Transfer-Encoding: base64")
        lines.append("")
        lines.append(contentsOf: wrap(Data(body.utf8).base64EncodedString(), width: 76))
        return lines.joined(separator: "\r\n") + "\r\n.\r\n"
    }

    static func encodeWord(_ s: String) -> String {
        // 纯 ASCII 直接原样，避免多余编码
        if s.unicodeScalars.allSatisfy({ $0.value < 128 }) && !s.contains("?") { return s }
        return "=?UTF-8?B?\(Data(s.utf8).base64EncodedString())?="
    }

    static func wrap(_ s: String, width: Int) -> [String] {
        var out: [String] = []
        var idx = s.startIndex
        while idx < s.endIndex {
            let end = s.index(idx, offsetBy: width, limitedBy: s.endIndex) ?? s.endIndex
            out.append(String(s[idx..<end]))
            idx = end
        }
        return out
    }
}
