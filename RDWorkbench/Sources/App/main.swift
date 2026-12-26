import SwiftUI
import AppKit
import Darwin

// MARK: - 单实例守卫
//
// 正常 GUI 启动（不带任何 -- 参数）只允许一个实例：
// 双击 Dock、launchd 看护、build.sh 重启可能同时拉起两个进程，双实例会抢 SQLite 与飞书长连接
// （库是单文件 + 串行锁，无 WAL/busy_timeout）。已有实例时激活它的窗口，然后当前进程直接退出（exit 0）。
//
// 自检 / 命令行参数（--xxx）不参与守卫：它们是独立的短命进程，需要与运行中的实例并存
// （如 --feishu-confirm-live 要在应用保持长连接时执行）。
//
// 实现用 flock 而不是「查同名进程」：flock 对并发启动也是原子的，进程退出（含崩溃）时系统自动释放。

enum SingleInstance {
    private static var lockFD: Int32 = -1

    /// true = 可以继续启动；false = 已有实例，当前进程应退出
    static func acquireOrActivateExisting() -> Bool {
        let args = CommandLine.arguments.dropFirst()
        // --open-* / --hermes-* 是 GUI 导航参数（截图/验收脚本用），仍然只能有一个实例；
        // 其余 --xxx 是短命自检/CLI，需要与运行中的实例并存。
        let guiArg = { (arg: String) in arg.hasPrefix("--open-") || arg.hasPrefix("--hermes-") }
        if args.contains(where: { $0.hasPrefix("--") && !guiArg($0) }) { return true }

        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/RDWorkbench_lw", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("app.lock").path
        let fd = open(path, O_CREAT | O_RDWR, 0o600)
        if fd < 0 { return true }                       // 拿不到锁文件就不拦，别把用户挡在门外

        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            lockFD = fd                                  // 进程存活期间一直持有
            return true
        }
        close(fd)
        if let bid = Bundle.main.bundleIdentifier {
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: bid) {
                running.activate(options: [.activateAllWindows])
            }
        }
        return false
    }
}

// MARK: - 程序入口
//
// 整棵树只有一个窗口：RootView（未解锁时先出 LockView）。
// 全局状态 AppState 用 environmentObject 往下传，所有页面共享同一个 Store。
// AppDelegate 负责退出/通知这类 AppKit 生命周期，Scheduler 负责定时任务。
//
// 命令行参数不在这里判断：AppState.init 里会先处理 --reset-lock / --modules /
// 各种 --xxx-smoke，处理完直接 exit，真正进 UI 的只剩普通启动。

@main
enum Launcher {
    static func main() {
        guard SingleInstance.acquireOrActivateExisting() else { return }
        LocalServer.shared.startIfNeeded()
        RDWorkbenchApp.main()
    }
}

struct RDWorkbenchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppState()
    @StateObject private var remote = RemoteSession()

    init() {
        // 设计系统为固定浅色（DSColor 全部硬编码浅色值），
        // 必须锁定 App 外观为 aqua，否则系统深色模式下
        // List / TextEditor / 无显式颜色的文字会变黑底白字。
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(remote)
                .frame(minWidth: 1180, minHeight: 760)
                .preferredColorScheme(.light)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            CommandMenu("工作台") {
                Button("立即锁定") { app.lock() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(!app.lockEnabled)
            }
        }
    }
}
