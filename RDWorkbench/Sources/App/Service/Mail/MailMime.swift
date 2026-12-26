import Foundation
import CoreFoundation

// MARK: - MIME 解析
//
// 职责：把 IMAP 拉回的整封 RFC822 原文解析成「主题 / 发件人 / 收件人 / 时间 / 纯文本正文 / 原始 HTML」。
// 位置：Service/Mail 解析层，被 MailService.sync 调用；纯函数不碰数据库与网络，单测可直接断言。
// 注意：parse / decodeHeader / decodeData / parseDate / param 的签名被 tests/unit/UnitTests.swift 依赖，不能改；
//       正文优先取 text/plain，没有时用 HTML 降级成文本——列表预览、搜索、AI 摘要都靠这段文本。
//
// 邮件原文形态：头部 + 正文（可能多部分、可能 base64/QP 编码、可能 GBK），写库前统一成本地格式。

enum MailMime {

    struct Parsed {
        var subject: String = ""
        var fromName: String = ""
        var fromAddr: String = ""
        var toAddrs: String = ""
        var date: String = ""
        var body: String = ""          // 纯文本（列表预览 / 搜索 / AI 用）
        var htmlBody: String = ""      // 原始 HTML（阅读页用 WKWebView 渲染）
    }

    // MARK: 入口

    static func parse(_ data: Data) -> Parsed {
        let (head, body) = splitHeadersBody(data)
        let h = headers(head)
        var p = Parsed()
        p.subject = decodeHeader(h["subject"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if p.subject.isEmpty { p.subject = "（无主题）" }

        let from = decodeHeader(h["from"] ?? "")
        let addr = parseAddress(from)
        p.fromName = addr.name
        p.fromAddr = addr.addr
        p.toAddrs = decodeHeader(h["to"] ?? "")
        p.date = parseDate(h["date"] ?? "")
        let (plain, html) = extractBodies(headers: h, body: body, depth: 0)
        p.htmlBody = html.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = plain
        // 没有 plain 部分时用 HTML 降级成文本，保证列表预览 / AI 仍有内容
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !p.htmlBody.isEmpty {
            text = htmlToText(p.htmlBody)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        p.body = trimmed.isEmpty ? "（无正文）" : trimmed
        return p
    }

    // MARK: 头/体拆分

    static func splitHeadersBody(_ data: Data) -> (String, Data) {
        for sep in ["\r\n\r\n", "\n\n"] {
            if let r = data.range(of: Data(sep.utf8)) {
                let head = String(decoding: data[data.startIndex..<r.lowerBound], as: UTF8.self)
                return (head, Data(data[r.upperBound...]))
            }
        }
        return ("", data)
    }

    /// 头字段折行展开（续行以空格/Tab 开头）
    static func headers(_ raw: String) -> [String: String] {
        var dict: [String: String] = [:]
        var current = ""
        for line in raw.components(separatedBy: "\n") {
            let l = line.replacingOccurrences(of: "\r", with: "")
            if (l.hasPrefix(" ") || l.hasPrefix("\t")), !current.isEmpty {
                dict[current] = (dict[current] ?? "") + " " + l.trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let idx = l.firstIndex(of: ":") else { continue }
            let k = String(l[l.startIndex..<idx]).trimmingCharacters(in: .whitespaces).lowercased()
            let v = String(l[l.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
            if dict[k] == nil { dict[k] = v }
            current = k
        }
        return dict
    }

    // MARK: 正文抽取

    /// 同时抽取纯文本与 HTML 正文；HTML 版渲染效果通常更好（部分营销邮件的 plain 版本是坏的）
    static func extractBodies(headers h: [String: String], body: Data, depth: Int) -> (plain: String, html: String) {
        // 递归深度上限：异常邮件可能 multipart 自引用/嵌套过深，不设上限会栈溢出
        guard depth < 5 else { return ("", "") }
        let ct = (h["content-type"] ?? "text/plain")
        if ct.lowercased().hasPrefix("multipart/") {
            guard let boundary = param(ct, "boundary") else { return ("", "") }
            var plain = ""
            var html = ""
            for part in splitParts(body, boundary: boundary) {
                let (ph, pb) = splitHeadersBody(part)
                let phd = headers(ph)
                let pct = (phd["content-type"] ?? "").lowercased()
                if pct.hasPrefix("multipart/") {
                    let sub = extractBodies(headers: phd, body: pb, depth: depth + 1)
                    if plain.isEmpty { plain = sub.plain }
                    if html.isEmpty { html = sub.html }
                    continue
                }
                if phd["content-disposition"]?.lowercased().contains("attachment") == true { continue }
                if !pct.hasPrefix("text/") { continue }
                let decoded = decodeTransfer(pb, encoding: phd["content-transfer-encoding"] ?? "")
                let charset = param(phd["content-type"] ?? "", "charset") ?? "utf-8"
                let text = decodeData(decoded, charset: charset)
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                if pct.hasPrefix("text/html") {
                    if html.isEmpty { html = text }
                } else if plain.isEmpty {
                    plain = text
                }
            }
            return (plain, html)
        }
        if h["content-disposition"]?.lowercased().contains("attachment") == true { return ("", "") }
        let low = ct.lowercased()
        if !low.hasPrefix("text/") { return ("", "") }
        let decoded = decodeTransfer(body, encoding: h["content-transfer-encoding"] ?? "")
        let charset = param(ct, "charset") ?? "utf-8"
        let text = decodeData(decoded, charset: charset)
        return low.hasPrefix("text/html") ? ("", text) : (text, "")
    }

    /// 按 boundary 切分多部分
    static func splitParts(_ body: Data, boundary: String) -> [Data] {
        let marker = Data(("--" + boundary).utf8)
        var hits: [Range<Data.Index>] = []
        var start = body.startIndex
        while start < body.endIndex, let r = body.range(of: marker, in: start..<body.endIndex) {
            hits.append(r)
            start = r.upperBound
        }
        // 一个 boundary 命中只可能是正文里恰好出现同名字符串；至少两次才是真的多部分，
        // 否则返回空数组，让上层按单部分正文处理（别把正文切碎）
        guard hits.count >= 2 else { return [] }
        var parts: [Data] = []
        for i in 0..<(hits.count - 1) {
            var s = hits[i].upperBound
            var e = hits[i + 1].lowerBound
            // 跳过 boundary 后面的换行
            while s < e, body[s] == 0x0D || body[s] == 0x0A { s += 1 }
            while e > s, body[e - 1] == 0x0D || body[e - 1] == 0x0A { e -= 1 }
            if e > s { parts.append(Data(body[s..<e])) }
        }
        return parts
    }

    // MARK: 编码解码

    static func decodeTransfer(_ data: Data, encoding: String) -> Data {
        let e = encoding.lowercased()
        if e.contains("base64") {
            let clean = Data(String(decoding: data, as: UTF8.self)
                .components(separatedBy: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=").inverted)
                .joined().utf8)
            return Data(base64Encoded: clean, options: .ignoreUnknownCharacters) ?? data
        }
        if e.contains("quoted-printable") {
            return decodeQP(data)
        }
        return data
    }

    static func decodeQP(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var out: [UInt8] = []
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0x3D { // '='
                // 软换行 =CRLF / =LF
                if i + 1 < bytes.count, bytes[i + 1] == 0x0D || bytes[i + 1] == 0x0A {
                    i += 1
                    while i < bytes.count, bytes[i] == 0x0D || bytes[i] == 0x0A { i += 1 }
                    continue
                }
                if i + 2 < bytes.count,
                   let hi = hexVal(bytes[i + 1]), let lo = hexVal(bytes[i + 2]) {
                    out.append(UInt8(hi * 16 + lo))
                    i += 3
                    continue
                }
            }
            out.append(b)
            i += 1
        }
        return Data(out)
    }

    private static func hexVal(_ b: UInt8) -> Int? {
        switch b {
        case 0x30...0x39: return Int(b - 0x30)
        case 0x41...0x46: return Int(b - 0x41 + 10)
        case 0x61...0x66: return Int(b - 0x61 + 10)
        default: return nil
        }
    }

    /// 按字符集解码（中文邮件常见 GBK/GB18030）
    static func decodeData(_ data: Data, charset: String) -> String {
        // 顺序有讲究：先 UTF-8（现代邮件主流）→ 按声明 charset 解 → 最后兜底 GB18030。
        // 反过来先猜 GB 会把 UTF-8 中文解成乱码，而且错得非常隐蔽。
        let cs = charset.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        func utf8() -> String? { String(data: data, encoding: .utf8) }
        if cs.isEmpty || cs.contains("utf-8") || cs.contains("utf8") || cs.contains("us-ascii") {
            return utf8() ?? String(decoding: data, as: UTF8.self)
        }
        if cs.contains("gb") || cs.contains("x-euc") || cs.contains("cp936") {
            let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            if let s = String(data: data, encoding: String.Encoding(rawValue: enc)) { return s }
        }
        if cs.contains("big5") {
            let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
            if let s = String(data: data, encoding: String.Encoding(rawValue: enc)) { return s }
        }
        if cs.contains("iso-8859-1") || cs.contains("latin") {
            return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
        }
        let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: enc)) ?? utf8() ?? String(decoding: data, as: UTF8.self)
    }

    /// RFC 2047 编码字：=?UTF-8?B?xxx?= / =?GBK?Q?xxx?=
    static func decodeHeader(_ raw: String) -> String {
        guard raw.contains("=?") else { return raw }
        // 逐个编码字解码再拼接（不能整段 replace）：一封邮件的主题常混着编码段和普通文本段
        guard let re = try? NSRegularExpression(pattern: "=\\?([^?]+)\\?([BbQq])\\?([^?]*)\\?=") else { return raw }
        let ns = raw as NSString
        let matches = re.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return raw }

        var out = ""
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            }
            let charset = ns.substring(with: m.range(at: 1))
            let enc = ns.substring(with: m.range(at: 2)).uppercased()
            let text = ns.substring(with: m.range(at: 3))
            var data: Data
            if enc == "B" {
                data = Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? Data()
            } else {
                let qp = text.replacingOccurrences(of: "_", with: " ")
                data = decodeQP(Data(qp.utf8))
            }
            out += decodeData(data, charset: charset)
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length { out += ns.substring(from: cursor) }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 字段解析

    static func param(_ header: String, _ key: String) -> String? {
        guard let m = MailWire.firstMatch("\(key)\\s*=\\s*(\"([^\"]*)\"|[^;\\s]+)", in: header), m.count >= 3 else { return nil }
        let quoted = m.count > 2 ? m[2] : ""
        let raw = m[1]
        let value = quoted.isEmpty ? raw : quoted
        return value.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
    }

    static func parseAddress(_ raw: String) -> (name: String, addr: String) {
        if let m = MailWire.firstMatch("<([^>]+)>", in: raw), m.count >= 2 {
            let addr = m[1].trimmingCharacters(in: .whitespaces)
            var name = raw
            if let lt = raw.firstIndex(of: "<") {
                name = String(raw[raw.startIndex..<lt])
            }
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t"))
            return (name, addr)
        }
        return ("", raw.trimmingCharacters(in: .whitespaces))
    }

    static func parseDate(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return DateUtil.now() }
        let cleaned = s.components(separatedBy: " (").first ?? s   // 去掉 "(CST)" 注释
        // 各服务商日期写法不一（有无秒、两位年、DD-MMM），逐格式尝试；
        // 全失败时回退当前时间，保证 mail_date 永远可排序，而不是留空把列表弄乱
        let fmts = ["EEE, d MMM yyyy HH:mm:ss Z",
                    "EEE, d MMM yyyy HH:mm Z",
                    "d MMM yyyy HH:mm:ss Z",
                    "EEE, d MMM yy HH:mm:ss Z",
                    "dd-MMM-yyyy HH:mm:ss Z"]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for f in fmts {
            df.dateFormat = f
            if let d = df.date(from: cleaned) { return DateUtil.fmt.string(from: d) }
        }
        return DateUtil.now()
    }

    // MARK: HTML 转文本

    static func htmlToText(_ html: String) -> String {
        var s = html
        for tag in ["style", "script", "head"] {
            s = s.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: "", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)</(p|div|tr|li|h[1-6])>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?i)<(p|div|tr|li|h[1-6])[^>]*>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities: [(String, String)] = [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"),
                                           ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: "&#(\\d+);", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
