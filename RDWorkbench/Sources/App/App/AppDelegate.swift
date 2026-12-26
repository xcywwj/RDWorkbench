// NSApplicationDelegate 装配点：系统通知授权、点击通知跳页、前台横幅。
//
// 分层位置：App 层，main.swift 通过 @NSApplicationDelegateAdaptor 挂载，只做生命周期到系统能力的接线。
// 维护注意：无 bundle 的 CLI 进程访问 UNUserNotificationCenter 会崩溃，Bundle 判空守卫别删；
// 点通知 → 广播 .wbNavigate，由 ShellView 消费并校验模块是否启用。

import AppKit
import UserNotifications

// MARK: - App 生命周期挂载（main.swift 通过 @NSApplicationDelegateAdaptor 装配）

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().delegate = self
        // 通知开关默认开：启动即请求授权（系统只会弹一次）
        if Notifier.enabledPref {
            Notifier.requestAuth()
        }
    }

    /// 点 Dock 图标 / 「显示全部窗口」：没有可见窗口时把主窗口唤回来。
    /// 没有这段时，SwiftUI 关掉最后一个窗口后应用还在跑却再也打不开（只能杀进程重启）。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            WindowKeeper.shared.restoreIfNeeded()
        }
        return true
    }

    /// 正常退出时释放防睡断言（崩溃时由系统回收）
    func applicationWillTerminate(_ notification: Notification) {
        LocalServer.shared.stop()
        PowerGuard.shared.stop()
    }

    /// 点击通知 → 跳到对应页面
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let route = response.notification.request.content.userInfo["route"] as? String ?? ""
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .wbNavigate, object: route)
        }
        completionHandler()
    }

    /// 应用在前台时也显示横幅（macOS 默认前台不弹）
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
