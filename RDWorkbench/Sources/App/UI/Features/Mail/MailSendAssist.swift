import Foundation
import AppKit

// MARK: - 发信辅助（调起系统邮件客户端 + 最佳发送时间）
//
// 职责：账户没配 SMTP 时用 mailto 调起系统邮件客户端兜底；给发送队列算「最佳送达时间」。
// 位置：UI/Features/Mail 展示层，纯本地规则 + 系统调用，不依赖网络与 Store。
// 注意：时间窗口（工作日 9:30 前顺延到 9:30、14:00 前顺延到 14:00、之后顺延到次个工作日）是产品约定，
//       改窗口会让已加入队列的计划发送时间口径变化。

enum MailComposer {
    static func openInMailClient(to: String, subject: String, body: String) {
        var comps = URLComponents()
        comps.scheme = "mailto"
        comps.path = to
        comps.queryItems = [URLQueryItem(name: "subject", value: subject),
                            URLQueryItem(name: "body", value: body)]
        if let url = comps.url { NSWorkspace.shared.open(url) }
    }
}

// MARK: - 发送时间建议（本地规则，发送助理用）

enum MailSendAssist {
    /// 最佳送达：工作日 9:30-10:30 / 14:00-15:00，其余时间顺延到下一个窗口
    static func suggestSendTime(from date: Date = Date()) -> String {
        let cal = Calendar.current
        var d = date
        let hour = cal.component(.hour, from: d)
        if hour < 9 {
            d = cal.date(bySettingHour: 9, minute: 30, second: 0, of: d) ?? d
        } else if hour < 14 {
            d = cal.date(bySettingHour: 14, minute: 0, second: 0, of: d) ?? d
        } else {
            d = cal.date(byAdding: .day, value: 1, to: d) ?? d
            d = cal.date(bySettingHour: 9, minute: 30, second: 0, of: d) ?? d
        }
        // 跳周末
        while cal.isDateInWeekend(d) {
            d = cal.date(byAdding: .day, value: 1, to: d) ?? d
        }
        return DateUtil.fmt.string(from: d)
    }

    static func hoursUntil(_ sendAt: String) -> Double? {
        guard let d = DateUtil.parse(sendAt) else { return nil }
        return d.timeIntervalSince(Date()) / 3600
    }
}
