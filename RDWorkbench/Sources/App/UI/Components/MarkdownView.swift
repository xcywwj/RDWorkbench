// 轻量 Markdown 渲染器：MDParser（块级切分）+ MarkdownView（按 DS 令牌渲染）+ 解析缓存。
//
// 分层位置：UI/Components 的通用展示组件，被 AI 回答、邮件正文、笔记阅读等页面复用；
// 纯解析逻辑（MDParser / MDBlock）不依赖 SwiftUI，单测直接对它断言。
// 维护注意：块级为什么自己解析——AttributedString(markdown:) 只处理行内语法，表格 / 代码块会整段失效，
// 而 AI 输出里表格占比很高；解析规则有单测（UnitTests 的 MDParser 组），改切分逻辑先跑单测。

import SwiftUI

/// 一个块级元素。key 给 ForEach 当身份标识：正文不变时视图不重建，流式输出也不会闪。
enum MDBlock: Hashable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(lang: String, content: String)
    case bullet(items: [String], ordered: Bool)
    case table(header: [String], rows: [[String]])
    case quote(String)
    case divider

    var key: String {
        switch self {
        case .heading(let l, let t): return "h\(l)-\(t)"
        case .paragraph(let t): return "p-\(t)"
        case .code(let l, let c): return "c\(l)-\(c)"
        case .bullet(let items, let o): return "b\(o)-\(items.joined())"
        case .table(let h, let r): return "t-\(h.joined())-\(r.count)"
        case .quote(let t): return "q-\(t)"
        case .divider: return "hr"
        }
    }
}

enum MDParser {
    /// 单趟行扫描：每个分支负责「吃掉」自己这一块的若干行，吃完把 i 推到下一块开头。
    /// 不用正则整篇替换的原因：AI 输出经常有未闭合代码块、表格缺列，逐行扫才能局部容错。
    static func parse(_ text: String) -> [MDBlock] {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var blocks: [MDBlock] = []
        var i = 0

        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.isEmpty { i += 1; continue }

            // 代码块（支持 ```lang ... ```）：遇到未闭合的围栏也一路吃到文末，
            // 否则半截代码会被当成段落，把后面的表格/列表全部解错。
            if line.hasPrefix("```") {
                let lang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                i += 1
                var body: [String] = []
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    body.append(lines[i]); i += 1
                }
                i += 1
                blocks.append(.code(lang: lang, content: body.joined(separator: "\n")))
                continue
            }

            // 表格：表头行 + |---| 分隔行。必须看到分隔行才认表，
            // 否则正文里随便一个「A | B」都会被切成表格。
            if line.contains("|"), i + 1 < lines.count, isSeparatorRow(lines[i + 1]) {
                let header = cells(line)
                i += 2
                var rows: [[String]] = []
                while i < lines.count, lines[i].contains("|"),
                      !lines[i].trimmingCharacters(in: .whitespaces).isEmpty,
                      !isSeparatorRow(lines[i]) {
                    rows.append(cells(lines[i]))
                    i += 1
                }
                blocks.append(.table(header: header, rows: rows))
                continue
            }

            // 标题
            if let m = headingLevel(line) {
                blocks.append(.heading(level: m.0, text: m.1))
                i += 1
                continue
            }

            // 分割线：只有前面已经有块时才插，避免开头/结尾的 --- 生成空分割线
            if line.count >= 3, line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) {
                if !blocks.isEmpty { blocks.append(.divider) }
                i += 1
                continue
            }

            // 列表（连续）
            if isBullet(line) || isOrdered(line) {
                let ordered = isOrdered(line)
                var items: [String] = []
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if ordered, let c = orderedContent(l) { items.append(c); i += 1 }
                    else if !ordered, let c = bulletContent(l) { items.append(c); i += 1 }
                    else { break }
                }
                blocks.append(.bullet(items: items, ordered: ordered))
                continue
            }

            // 引用（连续）
            if line.hasPrefix(">") {
                var content: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    content.append(String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.quote(content.joined(separator: " ")))
                continue
            }

            // 段落：一直收到下一个块起始行为止；para 为空说明当前行谁也认不出，
            // 就 i += 1 跳过，保证循环一定能前进（不会死循环）。
            var para: [String] = []
            while i < lines.count {
                let l = lines[i].trimmingCharacters(in: .whitespaces)
                if l.isEmpty || l.hasPrefix("```") || isBullet(l) || isOrdered(l) || l.hasPrefix(">")
                    || headingLevel(l) != nil
                    || (l.contains("|") && i + 1 < lines.count && isSeparatorRow(lines[i + 1])) { break }
                para.append(l)
                i += 1
            }
            if para.isEmpty { i += 1 } else { blocks.append(.paragraph(para.joined(separator: "\n"))) }
        }
        return blocks
    }

    private static func headingLevel(_ line: String) -> (Int, String)? {
        var count = 0
        for ch in line { if ch == "#" { count += 1 } else { break } }
        guard count >= 1, count <= 6, count < line.count else { return nil }
        let rest = String(line.dropFirst(count))
        guard rest.first == " " || rest.first == "\t" else { return nil }
        return (count, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func cells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s = String(s.dropFirst()) }
        if s.hasSuffix("|") { s = String(s.dropLast()) }
        return s.split(separator: "|", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
    }

    private static func isSeparatorRow(_ line: String) -> Bool {
        let compact = line
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "|", with: "")
            .replacingOccurrences(of: " ", with: "")
        return compact.count >= 3 && compact.allSatisfy { $0 == "-" || $0 == ":" }
    }

    private static func isBullet(_ l: String) -> Bool {
        l.hasPrefix("- ") || l.hasPrefix("* ") || l.hasPrefix("+ ")
    }

    private static func isOrdered(_ l: String) -> Bool { orderedContent(l) != nil }

    private static func bulletContent(_ l: String) -> String? {
        for p in ["- ", "* ", "+ "] where l.hasPrefix(p) { return String(l.dropFirst(p.count)) }
        return nil
    }

    private static func orderedContent(_ l: String) -> String? {
        guard let dot = l.firstIndex(of: "."), Int(l[l.startIndex..<dot]) != nil else { return nil }
        let after = l.index(after: dot)
        guard after < l.endIndex else { return "" }
        return String(l[after...]).trimmingCharacters(in: .whitespaces)
    }
}

struct MarkdownView: View {
    let text: String
    var size: CGFloat = 13.5

    // 解析结果走缓存：父视图每次刷新都会重算 body，不缓存就要把整篇重新解析一遍
    private var blocks: [MDBlock] { MDParserCache.blocks(for: text) }
    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            ForEach(blocks, id: \.key) { block in
                MDBlockView(block: block, size: size)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}

/// Markdown 解析缓存（按正文指纹，最多留 24 篇）
enum MDParserCache {
    private static var cache: [Int: [MDBlock]] = [:]
    private static var order: [Int] = []
    private static let limit = 24
    private static let lock = NSLock()

    static func blocks(for text: String) -> [MDBlock] {
        let key = text.hashValue
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()

        let parsed = MDParser.parse(text)

        lock.lock()
        if cache[key] == nil {
            cache[key] = parsed
            order.append(key)
            while order.count > limit { cache.removeValue(forKey: order.removeFirst()) }
        }
        lock.unlock()
        return parsed
    }
}

private struct MDBlockView: View {
    let block: MDBlock
    let size: CGFloat

    var body: some View {
        switch block {
        case .heading(let level, let text):
            let step: CGFloat = [5, 3.5, 1.5, 0.5, 0, 0][min(level, 6) - 1]
            inline(text)
                .font(.system(size: size + step, weight: .semibold))
                .foregroundStyle(DSColor.text)
                .padding(.top, level <= 2 ? DSSpacing.xs : 2)

        case .paragraph(let text):
            inline(text)
                .font(.system(size: size))
                .foregroundStyle(DSColor.textSecondary)
                .lineSpacing(3)

        case .code(let lang, let content):
            VStack(alignment: .leading, spacing: 0) {
                if !lang.isEmpty {
                    Text(lang.uppercased())
                        .font(DSFont.micro)
                        .foregroundStyle(DSColor.textTertiary)
                        .padding(.horizontal, DSSpacing.sm)
                        .padding(.top, 8)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(content)
                        .font(DSFont.mono)
                        .foregroundStyle(DSColor.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(DSSpacing.sm)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DSColor.surfaceAlt)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                    .stroke(DSColor.borderSoft, lineWidth: 1)
            )

        case .bullet(let items, let ordered):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .top, spacing: DSSpacing.xs) {
                        Text(ordered ? "\(idx + 1)." : "•")
                            .font(.system(size: size, weight: .medium))
                            .foregroundStyle(DSColor.primary)
                            .frame(width: ordered ? 18 : 8, alignment: .trailing)
                        inline(item)
                            .font(.system(size: size))
                            .foregroundStyle(DSColor.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

        case .table(let header, let rows):
            MDTableView(header: header, rows: rows, size: size)

        case .quote(let text):
            inline(text)
                .font(.system(size: size))
                .foregroundStyle(DSColor.textMuted)
                .padding(.leading, DSSpacing.sm)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DSColor.primarySoft.opacity(0.5))
                .overlay(alignment: .leading) {
                    Rectangle().fill(DSColor.primary).frame(width: 2.5)
                }
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.tag, style: .continuous))

        case .divider:
            Divider().background(DSColor.divider)
        }
    }

    /// 行内语法交给系统解析；解析失败（AI 输出里偶尔有畸形链接/星号）就原样显示，
    /// 宁可少一点样式也不能丢内容。
    private func inline(_ s: String) -> Text {
        if let attr = try? AttributedString(markdown: s,
                                            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attr)
        }
        return Text(s)
    }
}

private struct MDTableView: View {
    let header: [String]
    let rows: [[String]]
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            rowView(cells: header, isHeader: true)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                Divider().background(DSColor.borderSoft)
                rowView(cells: r, isHeader: false)
            }
        }
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                .stroke(DSColor.border, lineWidth: 1)
        )
    }

    private func rowView(cells: [String], isHeader: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { idx, c in
                cellView(c, strong: isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DSSpacing.sm)
                    .padding(.vertical, 8)
                if idx < cells.count - 1 {
                    Rectangle().fill(DSColor.borderSoft).frame(width: 1)
                }
            }
        }
        .background(isHeader ? DSColor.surfaceAlt : Color.clear)
    }

    @ViewBuilder
    private func cellView(_ s: String, strong: Bool) -> some View {
        let font = strong ? Font.system(size: size - 0.5, weight: .semibold) : Font.system(size: size - 0.5)
        let color = strong ? DSColor.text : DSColor.textSecondary
        if let attr = try? AttributedString(markdown: s,
                                            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            Text(attr).font(font).foregroundStyle(color)
        } else {
            Text(s).font(font).foregroundStyle(color)
        }
    }
}

/// 卡片 / 列表里的 Markdown 摘要：只渲染前 N 个块（标题、列表、表格、代码与正文走同一套渲染规则），
/// 不再手剥字符串——避免看到 `##`、`**` 这类原始语法。
/// 用在空间有限的地方（首页「今日报告」卡、列表预览）。
struct MarkdownPreview: View {
    let text: String
    var size: CGFloat = 11
    var maxBlocks: Int = 6

    private var blocks: [MDBlock] { Array(MDParserCache.blocks(for: text).prefix(maxBlocks)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(blocks, id: \.key) { MDBlockView(block: $0, size: size) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}

// MARK: - 卡片 / 单行摘要

extension MDParser {
    /// 把块级 Markdown 压成一段纯文本（去掉 # / 列表符号 / 表格管线 / 代码围栏），
    /// 行内标记（加粗、行内码）保留给 `MarkdownInlineText` 用 AttributedString 渲染。
    /// 用在空间很紧的地方：任务卡片的两行描述、项目列表的一句话说明。
    static func compact(_ text: String, separator: String = " · ") -> String {
        var parts: [String] = []
        for block in parse(text) {
            switch block {
            case .heading(_, let t): parts.append(t)
            case .paragraph(let t): parts.append(t.replacingOccurrences(of: "\n", with: " "))
            case .code(_, let c):
                if let first = c.split(separator: "\n").first { parts.append(String(first)) }
            case .bullet(let items, _): parts.append(items.joined(separator: separator))
            case .table(let header, _): parts.append(header.joined(separator: " / "))
            case .quote(let t): parts.append(t)
            case .divider: break
            }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: separator)
    }
}

/// 行内 Markdown 的 Text 包装：给卡片 / 一行说明用，可继续链 `.lineLimit(n)`。
/// 只处理行内语法（加粗、行内码、链接）；块级排版交给 `MarkdownView`。
struct MarkdownInlineText: View {
    let text: String

    var body: some View {
        if let attr = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attr)
        } else {
            Text(text)
        }
    }
}
