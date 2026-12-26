import Foundation

// MARK: - 飞书消息的 markdown 适配（纯文本 / post 富文本）
//
// 飞书两种消息形态对 markdown 的胃口都不一样：
//   · post 富文本：只认「中括号内联 markdown」，没有标题层级、没有表格；
//   · interactive 卡片：标题/引用观感也不同，而且 markdown 组件**不支持表格**。
// 所以发出去之前统一过一遍这里：标题转加粗、引用去符号、表格一律拆成条目式
// （表格要真表格时由 FeishuRichCard 换成卡片原生 table 组件，不走这个函数）。
// 纯文本兜底消息再走 plainText 把标记全扒掉。
//
// 全是无状态静态方法，不碰网络也不碰数据库，单独一个文件，方便拿真实消息对照调。

extension FeishuService {

    /// AI markdown 适配飞书文本渲染：标题转加粗、引用去符号、表格转条目式
    nonisolated static func feishuMarkdown(_ md: String) -> String {
        let lines = md.components(separatedBy: "\n")
        var out: [String] = []
        var i = 0
        while i < lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("|") {                       // 表格块整体收集
                var rows: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(lines[i])
                    i += 1
                }
                out.append(contentsOf: alignedTable(rows))
                continue
            }
            if t == "---" || t == "***" { out.append("———"); i += 1; continue }
            if let r = t.range(of: "^#{1,6}\\s+", options: .regularExpression) {
                out.append("**" + t[r.upperBound...].trimmingCharacters(in: .whitespaces) + "**")
                i += 1
                continue
            }
            if t.hasPrefix(">") {                       // 去掉引用符号，保留正文
                var l = t
                while l.hasPrefix(">") { l.removeFirst() }
                out.append(l.trimmingCharacters(in: .whitespaces))
                i += 1
                continue
            }
            out.append(lines[i])
            i += 1
        }
        var s = out.joined(separator: "\n")
        // ``` 配对校验：奇数个说明有未闭合代码块（截断或 AI 漏写），补一个闭合，
        // 否则飞书会把后面整段正文都渲染成代码
        let fenceCount = s.components(separatedBy: "```").count - 1
        if fenceCount % 2 == 1 { s += "\n```" }
        if s.count > 9000 {
            s = String(s.prefix(9000))
            // 截断可能切进代码块中间，同样校验配对
            let fc = s.components(separatedBy: "```").count - 1
            if fc % 2 == 1 { s += "\n```" }
            s += "\n\n…（内容过长已截断，完整内容在工作台会话里）"
        }
        return s
    }

    /// 中日韩字符按 2 列宽估算
    nonisolated static func displayWidth(_ s: String) -> Int {
        s.unicodeScalars.reduce(0) { w, c in
            w + ((c.value >= 0x2E80 && c.value <= 0x9FFF) || (c.value >= 0xFF00 && c.value <= 0xFF60) ? 2 : 1)
        }
    }

    nonisolated static func pad(_ s: String, to width: Int) -> String {
        s + String(repeating: " ", count: max(0, width - displayWidth(s)))
    }

    /// markdown 表格 → 条目式列表（飞书不支持表格语法；等宽对齐在手机窄屏必然折行错乱，
    /// 改为每条记录一个小条目、字段名带值，折行后依然可读）
    nonisolated static func alignedTable(_ rows: [String]) -> [String] {
        var data: [[String]] = []
        for r in rows {
            var cells = r.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if cells.first?.isEmpty == true { cells.removeFirst() }
            if cells.last?.isEmpty == true { cells.removeLast() }
            if !cells.isEmpty, cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ ":- ".contains($0) }) }) {
                continue    // 表头分隔行
            }
            if !cells.isEmpty { data.append(cells) }
        }
        guard data.count > 0 else { return [] }
        let header = data[0]
        let body = data.dropFirst()
        // 空表头（首行也是数据）时直接列值
        let hasHeader = header.contains { !$0.isEmpty }
        var out: [String] = []
        for row in body {
            var fields: [(String, String)] = []
            for c in 0..<max(header.count, row.count) {
                let name = c < header.count ? header[c] : ""
                let value = c < row.count ? row[c] : ""
                if value.isEmpty && name.isEmpty { continue }
                fields.append((name, value))
            }
            guard !fields.isEmpty else { continue }
            let singleLine = fields.map { f in
                f.1.isEmpty ? f.0 : (hasHeader && !f.0.isEmpty ? "\(f.0)：\(f.1)" : f.1)
            }.joined(separator: "｜")
            let total = displayWidth(singleLine)
            if total <= 44, !fields.contains(where: { displayWidth($0.1) > 30 }) {
                out.append("- " + singleLine)           // 短记录：一行放下
            } else {
                // 长记录：首个单元格作标题，其余「字段：值」逐行缩进
                var item = ""
                if let first = fields.first {
                    item = "- " + (first.1.isEmpty ? first.0 : first.1)
                    for f in fields.dropFirst() where !f.1.isEmpty {
                        item += "\n  " + (hasHeader && !f.0.isEmpty ? "\(f.0)：\(f.1)" : f.1)
                    }
                }
                out.append(item)
            }
        }
        return out
    }

    /// 轻量 markdown → 纯文本（飞书 text 消息不渲染 markdown）
    nonisolated static func plainText(_ md: String) -> String {
        var s = md
        s = s.replacingOccurrences(of: "```[a-zA-Z]*", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "```", with: "")
        s = s.replacingOccurrences(of: "\\*\\*([^*]+)\\*\\*", with: "$1", options: .regularExpression)
        // 行首 #/引用：逐行处理（regularExpression 的 ^ 只匹配串首）
        let lines = s.components(separatedBy: "\n").map { line -> String in
            var l = line
            while let r = l.range(of: "^#{1,6}\\s+", options: .regularExpression) { l.removeSubrange(r) }
            if l.hasPrefix("> ") { l.removeFirst(2) } else if l.hasPrefix(">") { l.removeFirst() }
            return l
        }
        s = lines.joined(separator: "\n")
        s = s.replacingOccurrences(of: "`", with: "")
        if s.count > 3500 {
            s = String(s.prefix(3500)) + "\n…（内容过长已截断，完整内容在工作台会话里）"
        }
        return s
    }
}
