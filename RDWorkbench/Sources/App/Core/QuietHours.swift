import Foundation

// 夜间静默：在指定时间段内不弹系统通知、不发飞书主动提醒。
// 只影响「推送」，不影响「落库」——邮件照常同步、值守照常入库、报告照常生成，
// 夜里攒下的飞书确认卡在静默结束后由 FeishuService.flushDeferredCards() 补发。
//
// 分层位置：Core 底座层。Notifier / MorningBrief / FeishuConfirm 都只调 current() 判断。
// 维护注意：
//   · 支持跨天窗口（22:00–08:00）：start > end 时按「≥start 或 <end」判断；
//   · start == end 视为关闭（不是全天静默）；配置非法时按「不静默」处理，不把人挡在静默里；
//   · 时间按本机时区判断，与服务器无关；
//   · 纯函数 isQuiet(...) / parseMinutes(...) 是单测覆盖点，改逻辑先看 tests/unit。

enum QuietHours {
    static let enabledKey = "quiet_hours_enabled"
    static let startKey = "quiet_hours_start"
    static let endKey = "quiet_hours_end"
    static let defaultStart = "22:00"
    static let defaultEnd = "08:00"

    // MARK: 配置读写（meta）

    static var isEnabled: Bool { (DB.shared.metaGet(enabledKey) ?? "1") != "0" }
    static var startText: String { normalized(DB.shared.metaGet(startKey), fallback: defaultStart) }
    static var endText: String { normalized(DB.shared.metaGet(endKey), fallback: defaultEnd) }

    static func setEnabled(_ on: Bool) {
        DB.shared.metaSet(enabledKey, on ? "1" : "0")
    }

    /// 保存起始/结束时间；非法格式返回 false 且不落库
    @discardableResult
    static func setStart(_ text: String) -> Bool {
        guard let m = parseMinutes(text) else { return false }
        DB.shared.metaSet(startKey, format(m))
        return true
    }

    @discardableResult
    static func setEnd(_ text: String) -> Bool {
        guard let m = parseMinutes(text) else { return false }
        DB.shared.metaSet(endKey, format(m))
        return true
    }

    /// 「22:00–08:00」展示用
    static var windowText: String { "\(startText)–\(endText)" }

    // MARK: 纯函数

    /// 当前是否处于静默时段
    static func current(now: Date = Date()) -> Bool {
        isQuiet(now: now, enabled: isEnabled, start: startText, end: endText)
    }

    /// 静默判定（纯函数，便于单测）
    static func isQuiet(now: Date, enabled: Bool,
                        start: String, end: String,
                        calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        guard let s = parseMinutes(start), let e = parseMinutes(end), s != e else { return false }
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        if s < e { return minute >= s && minute < e }   // 同日窗口
        return minute >= s || minute < e                 // 跨天窗口（22:00–08:00）
    }

    /// "22:00" / "8:5" → 分钟数；非法返回 nil
    static func parseMinutes(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces)
        let parts = t.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              h >= 0, h <= 23, m >= 0, m <= 59
        else { return nil }
        return h * 60 + m
    }

    /// 分钟数 → "22:00"
    static func format(_ minutes: Int) -> String {
        let m = max(0, min(minutes, 23 * 60 + 59))
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    private static func normalized(_ raw: String?, fallback: String) -> String {
        guard let raw, let m = parseMinutes(raw) else { return fallback }
        return format(m)
    }
}
