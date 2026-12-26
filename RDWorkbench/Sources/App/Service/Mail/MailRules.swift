import Foundation

// MARK: - 邮件本地规则与统计
//
// 职责：智能分类规则（本地零成本引擎）、粘贴导入解析、页头三项统计指标。
// 位置：Service/Mail 层；MailService 收信、导入 sheet、Agent 页都调它，纯函数为主（统计读 Store）。
// 注意：判定顺序「告警 > 营销 > 通知 > 工作」是产品约定，改顺序会让历史标签口径不一致；
//       MailImportParser 中英冒号都要认，删掉一种会解析不了用户粘贴的邮件。

// MARK: - 智能分类：规则引擎（本地、零成本、实时）
// 判定顺序：告警 > 营销 > 通知 > 工作（默认）

enum MailRules {
    static let labels = ["工作", "通知", "营销", "告警"]

    private static let alertKeys = ["告警", "报警", "异常", "失败", "宕机", "故障", "超时", "error", "alert", "failed", "down"]
    private static let promoKeys = ["优惠", "促销", "活动", "折扣", "限时", "退订", "unsubscribe", "newsletter", "推广", "试用", "抽奖"]
    private static let noticeKeys = ["通知", "账单", "续费", "发票", "订单", "验证码", "提醒", "回执", "receipt", "invoice", "notification", "系统"]

    static func classify(subject: String, from: String, body: String) -> String {
        let text = (subject + " " + from + " " + body).lowercased()
        func hit(_ keys: [String]) -> Bool { keys.contains { text.contains($0.lowercased()) } }
        if hit(alertKeys) { return "告警" }
        if hit(promoKeys) { return "营销" }
        if hit(noticeKeys) { return "通知" }
        return "工作"
    }

    /// 分类优先级（列表排序用）
    static func rank(_ label: String) -> Int {
        switch label {
        case "告警": return 0
        case "工作": return 1
        case "通知": return 2
        case "营销": return 3
        default: return 4
        }
    }
}

// MARK: - 导入解析（支持粘贴单封 / 批量：用 --- 或空行分隔的多封）

enum MailImportParser {
    struct Parsed {
        var subject: String
        var fromAddr: String
        var fromName: String
        var mailDate: String
        var body: String
    }

    static func split(_ raw: String) -> [String] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n---\n")
        if blocks.count > 1 { return blocks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        return [normalized.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }
    }

    /// 解析一封：首行若是「主题：xxx」等字段行则提取，否则首行当主题
    static func parse(_ block: String, fallbackAccount: MailAccount) -> Parsed {
        var p = Parsed(subject: "", fromAddr: fallbackAccount.address, fromName: "", mailDate: DateUtil.now(), body: block)
        var lines = block.components(separatedBy: "\n")
        var fields: [String: String] = [:]
        while let first = lines.first {
            let t = first.trimmingCharacters(in: .whitespaces)
            guard let sep = t.firstIndex(of: "：") ?? t.firstIndex(of: ":") else { break }
            let key = String(t[t.startIndex..<sep]).trimmingCharacters(in: .whitespaces)
            let value = String(t[t.index(after: sep)...]).trimmingCharacters(in: .whitespaces)
            let known = ["主题", "发件人", "收件人", "时间", "日期", "正文"]
            guard known.contains(key) else { break }
            fields[key] = value
            lines.removeFirst()
        }
        if let s = fields["主题"], !s.isEmpty { p.subject = s }
        else if let head = lines.first, !head.isEmpty, head.count <= 60 { p.subject = head.trimmingCharacters(in: .whitespaces); lines.removeFirst() }
        if let from = fields["发件人"], !from.isEmpty {
            if let lt = from.firstIndex(of: "<"), let gt = from.firstIndex(of: ">"), lt < gt {
                p.fromName = String(from[from.startIndex..<lt]).trimmingCharacters(in: .whitespaces)
                p.fromAddr = String(from[from.index(after: lt)..<gt])
            } else {
                p.fromAddr = from
            }
        }
        if let t = fields["时间"] ?? fields["日期"], !t.isEmpty { p.mailDate = t }
        let rest = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { p.body = rest }
        if p.subject.isEmpty { p.subject = "（无主题）" }
        return p
    }
}

// MARK: - 邮件统计（页头三指标）

enum MailStats {
    static func processedToday(_ store: Store) -> Int {
        let today = DateUtil.today()
        let imported = store.mails.filter { $0.createdAt.hasPrefix(today) }.count
        let actions = store.mailLogs.filter { $0.createdAt.hasPrefix(today) && $0.slug != "mail-digest" && $0.slug != "mail-sync" }.count
        return imported + actions
    }

    static func draftsToday(_ store: Store) -> Int {
        let today = DateUtil.today()
        return store.mailDrafts.filter { $0.createdAt.hasPrefix(today) }.count
    }

    /// 本周节省时长（估）：每次 AI 处理按 2 分钟人工成本折算
    static func savedHoursThisWeek(_ store: Store) -> Double {
        let start = Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date()
        let key = DateUtil.dayFmt.string(from: start)
        let ops = store.mailLogs.filter { $0.createdAt >= key }.count + store.mailDrafts.filter { $0.createdAt >= key }.count
        return Double(ops) * 2.0 / 60.0
    }

    static func countByLabel(_ store: Store, label: String) -> Int {
        store.mails.filter { $0.label == label }.count
    }
}
