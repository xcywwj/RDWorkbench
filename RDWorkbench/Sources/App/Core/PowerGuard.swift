import Foundation

// 7×24 常驻：防「系统闲置睡眠」+ 抑制 App Nap（屏幕关闭 / 窗口被遮挡时定时器不被降频）。
//
// 分层位置：Core 底座层，与业务无关；设置页开关与 AppState 启动时调用。
// 维护注意：
//   · 只用 ProcessInfo.beginActivity（.userInitiated + .idleSystemSleepDisabled）：
//     idleSystemSleepDisabled 挡闲置睡眠，userInitiated 同时抑制 App Nap。
//   · 只能防「闲置睡眠」；合盖、关机、断电不受影响——文案里不要写「永不睡眠」。
//   · activity 必须成对 begin/end；进程崩溃时由系统回收，不需要额外清理。
//   · 单元测试只覆盖纯静态的 enabled(pref:)，不碰 DB 与系统调用。

final class PowerGuard {
    static let shared = PowerGuard()
    static let metaKey = "power_guard_enabled"

    private var activity: NSObjectProtocol?

    private init() {}

    /// 默认开启（与设置页文案一致）：meta 无值或为 "1" 都算开
    static func enabled(pref: String?) -> Bool {
        guard let pref, !pref.isEmpty else { return true }
        return pref != "0"
    }

    var isEnabled: Bool { Self.enabled(pref: DB.shared.metaGet(Self.metaKey)) }
    var isActive: Bool { activity != nil }

    var statusText: String {
        if !isEnabled { return "已关闭：系统会按节能设置进入睡眠" }
        return isActive ? "生效中：系统闲置时不会睡眠（合盖仍会睡）" : "已开启，但当前未持有断言"
    }

    func startIfEnabled() {
        guard isEnabled else { return }
        start()
    }

    func setEnabled(_ on: Bool) {
        DB.shared.metaSet(Self.metaKey, on ? "1" : "0")
        if on { start() } else { stop() }
    }

    func start() {
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "研发管理工作台 7×24 常驻：定时收信 / 值守 / 飞书长连接")
    }

    func stop() {
        guard let a = activity else { return }
        ProcessInfo.processInfo.endActivity(a)
        activity = nil
    }
}
