// 系统通知封装 Notifier，以及通知路由名 .wbNavigate。
//
// 分层位置：Core 底座层，只依赖 UserNotifications 与 meta 开关；Scheduler 发通知，ShellView 收路由跳页。
// 维护注意：CLI 进程没有 bundle，访问 UNUserNotificationCenter 会直接崩溃，center 判空守卫必须留着；
// .wbNavigate 的 object 是 NavItem.rawValue 字符串，改路由名要同步 ShellView 的解析。

import Foundation
import UserNotifications

// MARK: - 通知点击跳转（object: NavItem rawValue 字符串，如 "mail" / "tasks" / "calendar"）

extension Notification.Name {
    static let wbNavigate = Notification.Name("wbNavigate")
    /// 首页「新建任务」→ 任务看板打开新建表单（object 无）
    static let wbNewTask = Notification.Name("wbNewTask")
}

// MARK: - 系统通知（UNUserNotificationCenter 封装）

enum Notifier {

    /// 无 bundle 的进程（CLI 探针）访问 UNUserNotificationCenter 会直接崩溃，统一在此拦截
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    /// 设置页总开关（默认开）
    static var enabledPref: Bool { (DB.shared.metaGet("notify_enabled") ?? "1") != "0" }
    static func setEnabledPref(_ on: Bool) { DB.shared.metaSet("notify_enabled", on ? "1" : "0") }

    static func currentState() async -> UNAuthorizationStatus {
        guard let center else { return .notDetermined }
        return await center.notificationSettings().authorizationStatus
    }

    /// 请求通知权限（首次会弹系统授权框）
    static func requestAuth(completion: @escaping (Bool) -> Void = { _ in }) {
        guard let center else { completion(false); return }
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    /// - Parameter force: 绕过夜间静默（只给设置页「发送测试通知」这类用户主动触发的场景用）
    static func post(title: String, body: String, route: String, force: Bool = false) {
        guard enabledPref, let center else { return }
        // 夜间静默：只抑制推送，不抑制落库（邮件/值守/报告照常写库）
        guard force || !QuietHours.current() else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["route": route]
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(req)
    }
}
