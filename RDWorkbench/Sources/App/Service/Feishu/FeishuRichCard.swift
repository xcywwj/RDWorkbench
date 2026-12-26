import Foundation

// MARK: - 富文本卡片：markdown + 原生表格
//
// 为什么单独一个文件：
//   飞书卡片的 markdown 组件只认加粗 / 斜体 / 代码 / 链接 / 列表这一小撮语法，
//   **不支持表格**。把 `| 指标 | 78 |` 直接塞进 markdown 组件，用户看到的就是
//   一串竖线（线上真的这么翻车过：服务器巡检报告里的表格全变成裸文本）。
//   卡片 JSON 里表格是独立组件（tag = table，列定义 + 行对象），能真正画出表格来，
//   所以发消息前要把 markdown 切成两种元素：文本段 → markdown 组件，表格段 → table 组件。
//
// 飞书这边的硬限制（代码里都有兜底，超了自动降级，不会丢内容）：
//   · 一张卡片最多放 5 个表格组件，多出来的转成条目式文本；
//   · table 组件只能挂在卡片根节点的 elements 下，不能嵌套；
//   · 客户端需要 v7.4+，更老的客户端会显示「请升级客户端」占位图；
//   · 单元格用 data_type=text，不渲染 markdown，所以单元格里的 ** / ` 会在清洗时剥掉。
//
// 只做「markdown 文本 → 卡片 JSON 元素」的纯转换，不联网、不读库，方便单测。

enum FeishuRichCard {

    /// 飞书限制：单张卡片最多 5 个表格组件
    static let maxTablesPerCard = 5

    /// 卡片 JSON（interactive 的 content）：文本段与表格段按原顺序排进 elements
    static func card(fromMarkdown md: String) -> [String: Any] {
        [
            "config": ["wide_screen_mode": true],
            "elements": elements(fromMarkdown: md),
        ]
    }

    /// markdown 里是否含表格（调用方据此决定走卡片还是富文本）
    static func containsTable(_ md: String) -> Bool {
        md.components(separatedBy: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }
    }

    /// 把 markdown 拆成卡片元素：文本段合并成一个 markdown 组件，表格段各自成一个 table 组件
    static func elements(fromMarkdown md: String) -> [[String: Any]] {
        var out: [[String: Any]] = []
        var textBuffer: [String] = []
        var tableCount = 0

        func flushText() {
            let text = textBuffer.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            textBuffer.removeAll()
            guard !text.isEmpty else { return }
            // 文本段仍走原有的适配（标题转加粗、引用去符号、表格条目化兜底）
            out.append(["tag": "markdown", "content": FeishuService.feishuMarkdown(text)])
        }

        let lines = md.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("|") else {
                textBuffer.append(lines[i])
                i += 1
                continue
            }
            // 连续以 | 开头的行算一个表格块
            var block: [String] = []
            while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                block.append(lines[i])
                i += 1
            }
            if tableCount < maxTablesPerCard, let table = tableElement(fromRows: block) {
                flushText()
                out.append(table)
                tableCount += 1
            } else {
                // 超限 / 解析不出数据行 → 退回条目式文本（宁可朴素，也不能出现裸竖线）
                textBuffer.append(contentsOf: FeishuService.alignedTable(block))
            }
        }
        flushText()

        if out.isEmpty {
            out.append(["tag": "markdown", "content": FeishuService.feishuMarkdown(md)])
        }
        return out
    }

    /// markdown 表格块 → 飞书 table 组件；解析不出有效数据行时返回 nil（由调用方降级）
    static func tableElement(fromRows rows: [String]) -> [String: Any]? {
        var dataRows: [[String]] = []
        var separator: [String]?

        for line in rows {
            let cells = splitCells(line)
            if isSeparatorRow(cells) {
                separator = cells
                continue
            }
            dataRows.append(cells)
        }
        guard !dataRows.isEmpty else { return nil }

        // 有分隔行时，第一行数据是表头；没有分隔行就整块当数据、表头留空。
        // 只有表头没有数据（或反面：只有分隔行）时返回 nil，交给上层降级成条目式——
        // 画一张空的表格没有意义，还不如把那一行当普通文本读。
        let header: [String]
        let body: [[String]]
        if separator != nil {
            guard dataRows.count > 1 else { return nil }
            header = dataRows[0]
            body = Array(dataRows.dropFirst())
        } else {
            header = []
            body = dataRows
        }
        guard !body.isEmpty else { return nil }

        let columnCount = min(50, max(header.count, body.map(\.count).max() ?? 0))
        guard columnCount > 0 else { return nil }

        let alignments = alignmentList(from: separator, count: columnCount)
        let names = (0..<columnCount).map { "c\($0)" }

        var columns: [[String: Any]] = []
        for idx in 0..<columnCount {
            let title = idx < header.count ? cleanCell(header[idx]) : ""
            columns.append([
                "name": names[idx],
                "display_name": title,
                "data_type": "text",
                "width": "auto",
                "horizontal_align": alignments[idx],
                "vertical_align": "top",
            ])
        }

        let rowObjects: [[String: Any]] = body.map { cells in
            var row: [String: Any] = [:]
            for idx in 0..<columnCount {
                row[names[idx]] = idx < cells.count ? cleanCell(cells[idx]) : ""
            }
            return row
        }

        return [
            "tag": "table",
            "page_size": min(10, max(1, rowObjects.count)),
            "row_height": "low",
            "freeze_first_column": true,
            "header_style": [
                "text_align": "left",
                "text_size": "normal",
                "background_style": "grey",
                "bold": true,
                "lines": 1,
            ],
            "columns": columns,
            "rows": rowObjects,
        ]
    }

    // MARK: - 解析细节

    /// 按未转义的 | 切单元格；行首行尾的 | 只是包裹符，不是单元格
    static func splitCells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }

        var cells: [String] = []
        var current = ""
        var chars = Array(s)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            // \| 是单元格里想表达的竖线本身
            if ch == "\\", i + 1 < chars.count, chars[i + 1] == "|" {
                current.append("|")
                i += 2
                continue
            }
            if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
            i += 1
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    /// `|---|---:|:---:|` 这种分隔行
    static func isSeparatorRow(_ cells: [String]) -> Bool {
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty else { return false }
            let core = c.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !core.isEmpty && core.allSatisfy { $0 == "-" }
        }
    }

    /// 分隔行里的冒号决定这一列的对齐
    static func alignmentList(from separator: [String]?, count: Int) -> [String] {
        (0..<count).map { idx in
            guard let separator, idx < separator.count else { return "left" }
            let c = separator[idx].trimmingCharacters(in: .whitespaces)
            let left = c.hasPrefix(":")
            let right = c.hasSuffix(":")
            if left && right { return "center" }
            if right { return "right" }
            return "left"
        }
    }

    /// 单元格清洗：text 类型不渲染 markdown，剥掉标记只留人眼读的内容
    static func cleanCell(_ raw: String) -> String {
        var s = raw
        // [文字](链接) → 文字（链接放单元格里只会变成一串长 URL）
        s = s.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "**", with: "")
        s = s.replacingOccurrences(of: "__", with: "")
        s = s.replacingOccurrences(of: "~~", with: "")
        s = s.replacingOccurrences(of: "`", with: "")
        s = s.replacingOccurrences(of: "<br>", with: " ")
        s = s.replacingOccurrences(of: "<br/>", with: " ")
        return s.trimmingCharacters(in: .whitespaces)
    }
}
