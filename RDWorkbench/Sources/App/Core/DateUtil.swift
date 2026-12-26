// 全工程共用的时间格式工具：所有日期字符串都走这里，别在业务代码里临时造 DateFormatter。
//
// 库里时间列统一是字符串（yyyy-MM-dd HH:mm 或 yyyy-MM-dd），fmt / dayFmt 就是这套约定；
// unit tests 依赖 DateUtil.parse 与 DateUtil.fmt.string 的行为，改格式等于改全部历史数据，别动。
// 格式化取的是本地时区（Calendar.current），跨时区场景要自己换算。
//
import Foundation

enum DateUtil {
    static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
    static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func now() -> String { fmt.string(from: Date()) }
    static func today() -> String { dayFmt.string(from: Date()) }
    static func day(offset: Int) -> String { dayFmt.string(from: Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()) }
    static func parse(_ s: String) -> Date? { fmt.date(from: s) ?? dayFmt.date(from: s) }

    /// 解析 git / ISO8601 时间（`2026-12-03T09:31:59+08:00`，带不带毫秒都认）
    static func date(fromISO s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// 把 ISO 时间转成库里的本地时间串（`yyyy-MM-dd HH:mm`），便于 relative() 复用
    static func localFromISO(_ s: String) -> String {
        guard let d = date(fromISO: s) else { return s }
        return fmt.string(from: d)
    }
    static func relative(_ s: String) -> String {
        guard let d = parse(s) else { return s }
        let diff = Date().timeIntervalSince(d)
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60)) 分钟前" }
        if diff < 86400 { return "\(Int(diff / 3600)) 小时前" }
        if diff < 86400 * 30 { return "\(Int(diff / 86400)) 天前" }
        return dayFmt.string(from: d)
    }
}
