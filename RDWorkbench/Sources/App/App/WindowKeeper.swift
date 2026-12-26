// 主窗口守护：关闭 = 隐藏，Dock 点击 / 「显示全部窗口」= 唤回。
//
// 背景：SwiftUI 的 WindowGroup 在关闭最后一个窗口后会把窗口销毁，而应用进程继续运行。
// 此时点 Dock 图标、按 ⌘⇧Tab、点菜单「窗口 → 显示全部窗口」都找不到可显示的窗口，
// 用户只能杀掉进程重启——这就是「工作站在运行但点不开」的成因。
//
// 做法：用 NSWindowDelegate 把关闭动作拦成 orderOut（窗口对象保留、场景不销毁），
// 再由 AppDelegate.applicationShouldHandleReopen 在无可见窗口时把窗口重新 orderFront。

import AppKit
import SwiftUI

@MainActor
final class WindowKeeper: NSObject, NSWindowDelegate {
    static let shared = WindowKeeper()

    private(set) weak var mainWindow: NSWindow?

    /// 绑定 SwiftUI WindowGroup 生成的窗口（只绑一次）
    func attach(_ window: NSWindow) {
        guard mainWindow !== window else { return }
        mainWindow = window
        window.delegate = self
        // 关闭后不释放对象，保证还能重新显示
        window.isReleasedWhenClosed = false
        // 设计稿：内容延伸到交通灯下方，顶栏自绘玻璃
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        // 系统交通灯默认贴在 28pt 标题栏顶部（视觉上偏上）；自绘顶栏是 52pt，
        // 把它们整体下移 12pt，与品牌行居中对齐。AppKit 会在布局/缩放时复原，需重绑。
        DispatchQueue.main.async { [weak self, weak window] in
            guard let window else { return }
            self?.alignTrafficLights(window)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, weak window] in
            guard let window else { return }
            self?.alignTrafficLights(window)
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didResizeNotification,
                     NSWindow.didBecomeKeyNotification,
                     NSWindow.didExitFullScreenNotification] {
            center.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                guard let window else { return }
                self?.alignTrafficLights(window)
            }
        }
    }

    /// 把系统交通灯整体下移 12pt：容器默认贴住顶栏顶部，视觉中心在 14pt；
    /// 下移后中心约 26pt，和 52pt 自绘顶栏的品牌行对齐。按钮本身仍是系统原生控件。
    private func alignTrafficLights(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        guard let close = window.standardWindowButton(.closeButton),
              let container = close.superview,
              let parent = container.superview else { return }
        let target = parent.bounds.height - container.bounds.height - 12
        guard abs(container.frame.origin.y - target) > 0.5 else { return }
        var frame = container.frame
        frame.origin.y = target
        container.frame = frame
    }

    /// 关闭按钮 / ⌘W：不销毁窗口，只隐藏
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === mainWindow else { return true }
        sender.orderOut(nil)
        return false
    }

    var hasVisibleMainWindow: Bool {
        guard let window = mainWindow else { return false }
        return window.isVisible
    }

    /// 没有可见主窗口时重新把它拉出来（Dock 点击、应用激活、菜单「显示全部窗口」）
    func restoreIfNeeded() {
        guard let window = mainWindow else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// 把承载它的 NSWindow 交给 WindowKeeper（不可见视图，挂到 RootView 背景上）。
/// 视图刚创建时可能还没挂进窗口，所以延迟重试几次。
struct WindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        attachWhenReady(view, attempts: 8)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private func attachWhenReady(_ view: NSView, attempts: Int) {
        DispatchQueue.main.async {
            if let window = view.window {
                WindowKeeper.shared.attach(window)
            } else if attempts > 0 {
                attachWhenReady(view, attempts: attempts - 1)
            }
        }
    }
}
