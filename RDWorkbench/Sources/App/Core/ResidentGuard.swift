import Foundation
import Darwin

// 7×24 常驻看护：把 App 交给 launchd（~/Library/LaunchAgents）托管，实现两件事：
//   1. 登录自启（RunAtLoad）
//   2. 崩溃/被杀自动拉起（KeepAlive.SuccessfulExit = false）
//
// 分层位置：Core 底座层，只做「生成 plist + 调 launchctl」，不含任何业务。
// 维护注意：
//   · KeepAlive 用 { SuccessfulExit: false }：崩溃（非 0 退出）会拉起，⌘Q 正常退出（exit 0）不会，
//     否则用户永远退不掉应用。
//   · 不用 SMAppService：本工程是 ad-hoc 签名（每次 build.sh 重建），登录项身份不稳定；
//     LaunchAgent 只依赖用户目录里的 plist，不需要 Developer ID、不需要 root。
//   · 与手动双击的关系：main.swift 有单实例守卫，重复启动会激活已有窗口后退出（exit 0），
//     所以 launchd 不会因「双开」反复拉起。
//   · 卸载分两种：deactivate() 只停自动拉起但保留当前进程（设置页用）；
//     uninstallAll() 连 job 一起摘掉（CLI 用）。
//   · plistXML / label / 路径拼接是纯函数，单元测试直接覆盖。

enum ResidentError: LocalizedError {
    case notInBundle
    case launchctl(String)

    var errorDescription: String? {
        switch self {
        case .notInBundle:
            return "当前不是从 .app 包内运行，无法配置常驻（请使用 /Applications 里的应用）"
        case .launchctl(let msg):
            return "launchctl 失败：\(msg.isEmpty ? "未知错误" : msg)"
        }
    }
}

enum ResidentGuard {
    static let label = "local.workbench.rd.lw.guardian"

    static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    static var logDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".rdworkbench_lw/logs", isDirectory: true)
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    /// 已安装 plist 里记录的可执行路径（用于发现「应用被挪走 / 路径变了」）
    static var installedExecutable: String? {
        guard let data = try? Data(contentsOf: launchAgentURL),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let args = obj["ProgramArguments"] as? [String],
              let exe = args.first
        else { return nil }
        return exe
    }

    /// 纯函数：LaunchAgent plist 文本（单测覆盖，不落盘）
    static func plistXML(label: String = ResidentGuard.label,
                         executablePath: String,
                         stdoutPath: String,
                         stderrPath: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(xmlEscape(label))</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(xmlEscape(executablePath))</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <dict>
                <key>SuccessfulExit</key>
                <false/>
            </dict>
            <key>ThrottleInterval</key>
            <integer>20</integer>
            <key>ProcessType</key>
            <string>Interactive</string>
            <key>LimitLoadToSessionType</key>
            <string>Aqua</string>
            <key>StandardOutPath</key>
            <string>\(xmlEscape(stdoutPath))</string>
            <key>StandardErrorPath</key>
            <string>\(xmlEscape(stderrPath))</string>
        </dict>
        </plist>
        """
    }

    /// 纯函数：XML 文本转义（路径里可能有中文、&、<）
    static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: - 状态

    static var isLoaded: Bool {
        runLaunchctl(["print", "gui/\(getuid())/\(label)"]).code == 0
    }

    static func statusText() -> String {
        guard isInstalled else { return "未开启：重启/崩溃/断电后不会自动回来" }
        guard let exe = installedExecutable else { return "配置文件存在但无法解析，建议重新开启" }
        let current = Bundle.main.executablePath ?? ""
        guard !current.isEmpty, exe == current else {
            return "已配置但路径不是当前应用（\(exe)），建议重新开启"
        }
        return isLoaded ? "已开启：开机自启 · 崩溃自动拉起" : "已配置，但当前尚未装载"
    }

    // MARK: - 安装 / 停用 / 卸载

    /// 开启常驻：写 plist + bootstrap。若当前进程不是 launchd 拉起的，本次运行还没有被看护，
    /// 需要调用 relaunchIntoGuardian() 让应用重启一次（设置页有对应按钮）。
    static func install() throws {
        guard let exe = Bundle.main.executablePath, exe.contains(".app/Contents/MacOS/") else {
            throw ResidentError.notInBundle
        }
        let fm = FileManager.default
        try fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: logDir, withIntermediateDirectories: true)

        let xml = plistXML(executablePath: exe,
                           stdoutPath: logDir.appendingPathComponent("guardian.out.log").path,
                           stderrPath: logDir.appendingPathComponent("guardian.err.log").path)
        // 已装载的旧 job 先摘掉，否则 bootstrap 会报 Input/output error
        _ = runLaunchctl(["bootout", "gui/\(getuid())/\(label)"])
        try xml.write(to: launchAgentURL, atomically: true, encoding: .utf8)

        let boot = runLaunchctl(["bootstrap", "gui/\(getuid())", launchAgentURL.path])
        if boot.code != 0 {
            // 老系统兜底
            let load = runLaunchctl(["load", "-w", launchAgentURL.path])
            if load.code != 0 {
                throw ResidentError.launchctl(boot.out.isEmpty ? load.out : boot.out)
            }
        }
        _ = runLaunchctl(["enable", "gui/\(getuid())/\(label)"])
    }

    /// 停用常驻（设置页「关闭」）：不让 launchd 再拉起，但保留当前进程继续运行。
    static func deactivate() {
        _ = runLaunchctl(["disable", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(at: launchAgentURL)
    }

    /// 彻底卸载（CLI 用）：摘掉 job + 删 plist + 重新打开未托管的应用。
    static func uninstallAll() {
        _ = runLaunchctl(["bootout", "gui/\(getuid())/\(label)"])
        _ = runLaunchctl(["enable", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(at: launchAgentURL)
        // 走 open 的参数数组，不经过 sh -c：应用路径里出现引号时不会拼接断裂或注入
        openApp(Bundle.main.bundlePath)
    }

    /// 让应用重启一次、由 launchd 托管（当前进程退出后，launchd kickstart 拉新进程）。
    /// 调用方应在调用本方法后立即退出应用。
    static func relaunchIntoGuardian() {
        let uid = getuid()
        let cmd = "/bin/sh -c 'sleep 1; /bin/launchctl kickstart gui/\(uid)/\(label) >/dev/null 2>&1'"
        runDetached(cmd)
    }

    // MARK: - 进程调用

    @discardableResult
    private static func runLaunchctl(_ args: [String]) -> (code: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
        } catch {
            return (-1, "\(error)")
        }
        p.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private static func runDetached(_ shellCommand: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", shellCommand]
        try? p.run()
    }

    /// 用 open 打开应用：参数数组传路径，不拼 shell 字符串。
    private static func openApp(_ path: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = [path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}
