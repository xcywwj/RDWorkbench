import Foundation
import AppKit
import Darwin

// MARK: - 代码工作区本机工具（code.git / code.build / ide.open）
//
// 协议见 workbench-server/docs/code-workspace.md §4 / §5。
//
// 安全边界：
//   · 目录白名单：~/Library/Application Support/RDWorkbench_lw/code-allowlist.json 的 "dirs"
//   · 构建命令白名单："builds": { "<规范化目录>": ["cmd", ...] }
//   · 首次遇到白名单外的目录 / (目录, 命令) → 主线程 NSAlert.runModal 让用户确认；
//     拒绝返回 {"status":"denied", ...}；确认后写入白名单。RDWB_CODE_AUTO_APPROVE=1 跳过弹窗直接允许
//     （自动化测试用，同样落盘）。
//   · 路径一律 realpath 规范化；不接受非绝对路径与 ".." 逃逸。
//   · git 命令复用 LocalGitService.run（GIT_TERMINAL_PROMPT=0 / BatchMode ssh），在后台任务执行。
//   · 构建：/bin/zsh -lc <cmd>，cwd=目录，独立进程组，stdout+stderr 合并写临时文件（不用管道，
//     避免 64KB 管道写满死锁）；超时 kill 进程组；只回传末尾 8000 字符。
//   · ide.open：~/Library/Application Support/RDWorkbench_lw/openidea/bin/openidea-server
//     + web/dist（兼容 dist）+ server-home；空闲端口 + 随机 token；轮询 /api/health 最多 20 秒；
//     同一 App 进程内按目录记住 URL / Process 引用。

struct CodeToolOutcome {
    let ok: Bool
    let json: String
}

enum CodeJSON {
    static func string(_ object: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"status\":\"error\",\"message\":\"结果 JSON 序列化失败\"}"
        }
        return text
    }
}

enum CodeArgs {
    static func string(_ args: [String: Any], _ key: String) -> String {
        if let s = args[key] as? String { return s }
        if let n = args[key] as? NSNumber { return n.stringValue }
        return ""
    }

    static func int(_ args: [String: Any], _ key: String) -> Int? {
        guard let value = args[key] else { return nil }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}

// MARK: - 目录白名单

struct CodeAllowlist: Codable {
    var dirs: [String] = []
    var builds: [String: [String]] = [:]
}

enum CodeAllowlistFile {
    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/RDWorkbench_lw", isDirectory: true)
            .appendingPathComponent("code-allowlist.json")
    }

    static func load() -> CodeAllowlist {
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode(CodeAllowlist.self, from: data) else {
            return CodeAllowlist()
        }
        return list
    }

    static func save(_ list: CodeAllowlist) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(list) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - 路径校验

enum CodePathResolution {
    case ok(String)
    case missing(String)
    case invalid(String)
}

enum CodePath {
    static func realPath(_ path: String) -> String? {
        guard let c = realpath(path, nil) else { return nil }
        defer { free(c) }
        return String(cString: c)
    }

    /// 校验并规范化一个应当存在的目录：绝对路径、不含 ..、存在且是目录 → realpath。
    static func resolveExistingDirectory(_ raw: String) -> CodePathResolution {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .invalid("缺少 path 参数") }
        if !trimmed.hasPrefix("/") { return .invalid("路径必须是绝对路径：\(trimmed)") }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        if parts.contains("..") { return .invalid("路径不能包含 ..：\(trimmed)") }
        let standardized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: standardized, isDirectory: &isDir) {
            return .missing(standardized)
        }
        if !isDir.boolValue { return .invalid("路径不是目录：\(trimmed)") }
        guard let resolved = realPath(standardized) else { return .invalid("无法解析目录路径：\(trimmed)") }
        return .ok(resolved)
    }
}

// MARK: - DeviceExecutor：白名单 + 确认弹窗

extension DeviceExecutor {
    var codeAutoApprove: Bool {
        ProcessInfo.processInfo.environment["RDWB_CODE_AUTO_APPROVE"] == "1"
    }

    func ensureAllowlistLoaded() {
        if codeAllowlist == nil { codeAllowlist = CodeAllowlistFile.load() }
    }

    func isDirectoryAllowed(_ path: String) -> Bool {
        ensureAllowlistLoaded()
        return codeAllowlist?.dirs.contains(path) ?? false
    }

    func allowDirectory(_ path: String) {
        ensureAllowlistLoaded()
        if codeAllowlist == nil { codeAllowlist = CodeAllowlist() }
        if codeAllowlist!.dirs.contains(path) { return }
        codeAllowlist!.dirs.append(path)
        CodeAllowlistFile.save(codeAllowlist!)
    }

    func isBuildAllowed(path: String, cmd: String) -> Bool {
        ensureAllowlistLoaded()
        return codeAllowlist?.builds[path]?.contains(cmd) ?? false
    }

    func allowBuild(path: String, cmd: String) {
        ensureAllowlistLoaded()
        if codeAllowlist == nil { codeAllowlist = CodeAllowlist() }
        var commands = codeAllowlist!.builds[path] ?? []
        if !commands.contains(cmd) { commands.append(cmd) }
        codeAllowlist!.builds[path] = commands
        CodeAllowlistFile.save(codeAllowlist!)
    }

    /// 首次访问某目录：主线程 NSAlert 确认。文案写明来源（工作台设备任务）与请求的操作。
    func askDirectoryAccess(path: String, repoIdText: String, operation: String) -> Bool {
        if codeAutoApprove { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "工作台请求访问本机目录"
        alert.informativeText = """
        \(path)

        请求来源：研发管理工作台的设备任务（repoId=\(repoIdText)）
        请求操作：\(operation)

        选择「允许」后本机会记住该目录，后续来自工作台的同类请求不再询问；选择「拒绝」则本次不执行。
        """
        alert.addButton(withTitle: "允许")
        alert.addButton(withTitle: "拒绝")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// 首次执行某条构建命令（或首次访问该目录）：主线程 NSAlert 确认。
    func askBuildCommand(path: String, cmd: String, repoIdText: String, needsDirectory: Bool) -> Bool {
        if codeAutoApprove { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "工作台请求在本机目录执行构建命令"
        let remember = needsDirectory
            ? "选择「允许」后本机会记住该目录与这条命令，后续相同请求不再询问"
            : "选择「允许」后本机会记住这条命令，后续相同请求不再询问"
        alert.informativeText = """
        目录：\(path)
        命令：\(cmd)

        请求来源：研发管理工作台的设备任务（repoId=\(repoIdText)）
        本机将用 /bin/zsh -lc 在该目录执行该命令，并把输出（最多末尾 8000 字符）回传给工作台。
        \(remember)；选择「拒绝」则本次不执行。
        """
        alert.addButton(withTitle: "允许执行")
        alert.addButton(withTitle: "拒绝")
        return alert.runModal() == .alertFirstButtonReturn
    }
}

// MARK: - DeviceExecutor：工具入口

extension DeviceExecutor {
    func runCodeTool(tool: String, arguments: [String: Any]) async -> CodeToolOutcome {
        switch tool {
        case "code.git": return await runCodeGit(arguments)
        case "code.build": return await runCodeBuild(arguments)
        case "ide.open": return await runIDEOpen(arguments)
        default:
            return simpleErrorOutcome("未知工具：\(tool)")
        }
    }

    func simpleErrorOutcome(_ message: String, status: String = "error") -> CodeToolOutcome {
        CodeToolOutcome(ok: false, json: CodeJSON.string(["status": status, "message": message]))
    }
}

// MARK: - code.git

struct CodeGitRun {
    let ok: Bool
    let payload: [String: Any]
}

enum CodeGit {
    static let stderrCap = 1024

    /// git 错误 → stderr（或 stdout）前 1KB
    static func message(for r: GitCommandResult) -> String {
        let err = r.error.trimmingCharacters(in: .whitespacesAndNewlines)
        let out = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = err.isEmpty ? out : err
        let clipped = String(text.prefix(stderrCap))
        return clipped.isEmpty ? "git 命令失败（退出码 \(r.exitCode)）" : clipped
    }

    static func failure(_ message: String) -> CodeGitRun {
        CodeGitRun(ok: false, payload: ["status": "error", "message": message])
    }

    /// 读取当前快照（branch / headSha / headSubject / dirtyCount / ahead / behind）。
    static func snapshot(root: String, message: String) -> CodeGitRun {
        do {
            let st = try LocalGitService.status(root: root)
            let subjectRun = LocalGitService.run(root, ["log", "-1", "--pretty=%s"], timeout: 15)
            let subject = subjectRun.ok
                ? String(subjectRun.output.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
                : ""
            return CodeGitRun(ok: true, payload: [
                "status": "ok",
                "branch": st.branch,
                "headSha": st.headSha,
                "headSubject": subject,
                "dirtyCount": st.changedCount,
                "ahead": st.ahead,
                "behind": st.behind,
                "message": message
            ])
        } catch {
            return CodeGitRun(ok: false, payload: [
                "status": "error",
                "message": "读取 Git 状态失败：\(error.localizedDescription)"
            ])
        }
    }

    /// 在后台任务里执行（调用方不得在主线程直接调用）。
    static func run(root: String, op: String) -> CodeGitRun {
        if op == "status" {
            return snapshot(root: root, message: "已获取本地 Git 状态")
        }

        // op == "sync"：先 fetch（不合并），再按上游关系决定是否 ff-only
        let fetch = LocalGitService.run(root, ["fetch", "--all", "--prune"], timeout: 180)
        if !fetch.ok {
            return failure("git fetch 失败：\(message(for: fetch))")
        }
        let before: LocalGitStatus
        do {
            before = try LocalGitService.status(root: root)
        } catch {
            return failure("git fetch 后读取状态失败：\(error.localizedDescription)")
        }

        if before.upstream.isEmpty {
            return snapshot(root: root, message: "当前分支没有上游分支，仅 fetch，未拉取")
        }
        if before.behind > 0 && before.ahead == 0 && before.isClean {
            let behind = before.behind
            let pull = LocalGitService.run(root, ["pull", "--ff-only"], timeout: 180)
            if !pull.ok {
                return failure("git pull --ff-only 失败：\(message(for: pull))")
            }
            return snapshot(root: root, message: "已同步（快进 \(behind) 个提交）")
        }

        let message: String
        if before.behind == 0 && before.ahead == 0 {
            message = "已是最新"
        } else if before.behind > 0 && before.ahead > 0 {
            message = "已 fetch；本地与远端已分叉（领先 \(before.ahead) / 落后 \(before.behind)），未自动合并"
        } else if before.behind > 0 {
            message = "已 fetch；工作区有 \(before.changedCount) 处未提交改动，未自动合并（落后 \(before.behind) 个提交）"
        } else {
            message = "已 fetch；本地领先 \(before.ahead) 个提交，无需拉取"
        }
        return snapshot(root: root, message: message)
    }
}

extension DeviceExecutor {
    func runCodeGit(_ args: [String: Any]) async -> CodeToolOutcome {
        let rawPath = CodeArgs.string(args, "path")
        let repoIdText = CodeArgs.string(args, "repoId")
        let opRaw = CodeArgs.string(args, "op").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let op = opRaw.isEmpty ? "sync" : opRaw
        guard op == "status" || op == "sync" else {
            return simpleErrorOutcome("不支持的 op：\(op)（只支持 status / sync）")
        }

        let canonical: String
        switch CodePath.resolveExistingDirectory(rawPath) {
        case .invalid(let message):
            return simpleErrorOutcome(message)
        case .missing(let path):
            return simpleErrorOutcome("本地目录不存在：\(path)", status: "missing")
        case .ok(let path):
            canonical = path
        }

        // 1) 必须是 git 仓库根（rev-parse --show-toplevel 与规范化 path 一致）；只读，后台跑
        let check = await Task.detached(priority: .userInitiated) { () -> (root: String?, error: String?) in
            let r = LocalGitService.run(canonical, ["rev-parse", "--show-toplevel"], timeout: 30)
            if !r.ok {
                return (nil, "不是 Git 仓库：\(CodeGit.message(for: r))")
            }
            let topRaw = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if topRaw.isEmpty { return (nil, "git rev-parse --show-toplevel 没有返回仓库根目录") }
            let topResolved = CodePath.realPath(topRaw)
                ?? URL(fileURLWithPath: topRaw).standardizedFileURL.path
            let same = topResolved == canonical
                || URL(fileURLWithPath: topRaw).standardizedFileURL.path == canonical
            if !same {
                return (nil, "路径不是 Git 仓库根目录：\(canonical)（仓库根：\(topResolved)）")
            }
            return (topResolved, nil)
        }.value
        if let error = check.error { return simpleErrorOutcome(error) }
        guard let root = check.root else { return simpleErrorOutcome("无法定位 Git 仓库根目录") }

        // 2) 本机目录白名单：首次需要用户确认
        if !isDirectoryAllowed(root) {
            let operation = op == "sync"
                ? "同步本地 Git 仓库（git fetch；落后且工作区干净时仅快进 pull）"
                : "读取本地 Git 仓库状态"
            if !askDirectoryAccess(path: root, repoIdText: repoIdText, operation: operation) {
                return simpleErrorOutcome("本机已拒绝访问目录 \(root)", status: "denied")
            }
            allowDirectory(root)
        }

        // 3) 后台执行 git（阻塞命令绝不在主线程跑）
        let outcome = await Task.detached(priority: .userInitiated) { () -> CodeGitRun in
            CodeGit.run(root: root, op: op)
        }.value
        return CodeToolOutcome(ok: outcome.ok, json: CodeJSON.string(outcome.payload))
    }
}

// MARK: - code.build：shell 执行

struct CodeShellResult {
    let exitCode: Int32
    let timedOut: Bool
    let output: String
    let truncated: Bool
    let launchError: String?
}

enum CodeShell {
    static let outputCap = 8000

    static func run(command: String, cwd: String, timeout: TimeInterval) async -> CodeShellResult {
        await Task.detached(priority: .userInitiated) {
            runSync(command: command, cwd: cwd, timeout: timeout)
        }.value
    }

    /// 同步执行：posix_spawn 起 /bin/zsh -lc，独立进程组（pgid = pid），超时杀整组。
    static func runSync(command: String, cwd: String, timeout: TimeInterval) -> CodeShellResult {
        let fm = FileManager.default
        let logPath = fm.temporaryDirectory
            .appendingPathComponent("rdwb-build-\(UUID().uuidString).log").path
        defer { try? fm.removeItem(atPath: logPath) }

        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }

        let addOut = logPath.withCString {
            posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, $0, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        }
        let addErr = logPath.withCString {
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, $0, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        }
        let addIn = posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        let addDir = posix_spawn_file_actions_addchdir_np(&actions, cwd)
        if addOut != 0 || addErr != 0 || addIn != 0 || addDir != 0 {
            return CodeShellResult(exitCode: -1, timedOut: false, output: "", truncated: false,
                                   launchError: "无法准备构建进程（file actions 错误 \(addOut)/\(addErr)/\(addIn)/\(addDir)）")
        }

        var attr: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)   // 0 → 子进程成为新进程组组长，pgid = pid

        var argv: [UnsafeMutablePointer<CChar>?] = ["/bin/zsh", "-lc", command].map { strdup($0) }
        argv.append(nil)
        defer { for p in argv { if let p { free(p) } } }

        // 环境变量继承当前进程（不依赖 _NSGetEnviron：Swift 的 Darwin 模块没导出它）
        var envp: [UnsafeMutablePointer<CChar>?] = ProcessInfo.processInfo.environment
            .map { strdup("\($0.key)=\($0.value)") }
        envp.append(nil)
        defer { for p in envp { if let p { free(p) } } }

        var pid: pid_t = 0
        let spawnResult = posix_spawn(&pid, "/bin/zsh", &actions, &attr, argv, envp)
        if spawnResult != 0 {
            return CodeShellResult(exitCode: -1, timedOut: false, output: "", truncated: false,
                                   launchError: "命令启动失败：\(String(cString: strerror(spawnResult)))")
        }

        var status: Int32 = 0
        var exited = false
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let r = waitpid(pid, &status, WNOHANG)
            if r == pid { exited = true; break }
            if r == -1 && errno == ECHILD { exited = true; break }
            if Date() >= deadline { break }
            Thread.sleep(forTimeInterval: 0.05)
        }

        var timedOut = false
        if !exited {
            timedOut = true
            kill(-pid, SIGTERM)   // 整个进程组（zsh + 子孙）
            let grace = Date().addingTimeInterval(3)
            while Date() < grace {
                let r = waitpid(pid, &status, WNOHANG)
                if r == pid || (r == -1 && errno == ECHILD) { exited = true; break }
                Thread.sleep(forTimeInterval: 0.05)
            }
            // shell 退了但子孙还可能赖着（忽略 SIGTERM）→ 对整个组补 SIGKILL
            kill(-pid, SIGKILL)
            let hard = Date().addingTimeInterval(5)
            while !exited && Date() < hard {
                let r = waitpid(pid, &status, WNOHANG)
                if r == pid || (r == -1 && errno == ECHILD) { exited = true; break }
                Thread.sleep(forTimeInterval: 0.05)
            }
            Thread.sleep(forTimeInterval: 0.2)   // 给同组残余进程一点被杀的时间（输出落盘）
        }

        let tail = readTail(path: logPath, maxCharacters: outputCap)
        let exitCode: Int32
        if timedOut {
            exitCode = 124
        } else if exited {
            let sig = status & 0x7f
            exitCode = sig == 0 ? ((status >> 8) & 0xff) : (128 + sig)
        } else {
            exitCode = -1
        }
        return CodeShellResult(exitCode: exitCode, timedOut: timedOut, output: tail.text,
                               truncated: tail.truncated, launchError: nil)
    }

    /// 读日志文件末尾：最多读最后 512KB，再取末尾 maxCharacters 个字符；truncated 表示前面有丢弃。
    static func readTail(path: String, maxCharacters: Int) -> (text: String, truncated: Bool) {
        guard let fh = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return ("", false)
        }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        let maxBytes: UInt64 = 512 * 1024
        let start: UInt64 = size > maxBytes ? size - maxBytes : 0
        try? fh.seek(toOffset: start)
        let data = (try? fh.read(upToCount: Int(size - start))) ?? Data()
        var text = String(decoding: data, as: UTF8.self)
        var truncated = start > 0
        if text.count > maxCharacters {
            text = String(text.suffix(maxCharacters))
            truncated = true
        }
        return (text, truncated)
    }
}

// MARK: - code.build：结果编码 + 工具流程

enum CodeBuildJSON {
    /// 构造 code.build 的结果 JSON；保证整个 JSON 字符串 ≤ 12000 字符
    /// （output 里的换行 / 引号转义会膨胀，所以按编码后的实际长度收缩 output，保留末尾）。
    static func encode(status: String, exitCode: Int, message: String,
                       output: String, truncated: Bool) -> CodeToolOutcome {
        var out = output
        var didCut = false
        while true {
            let payload: [String: Any] = [
                "status": status,
                "exitCode": exitCode,
                "message": message,
                "output": out,
                "truncated": truncated || didCut
            ]
            let json = CodeJSON.string(payload)
            if json.count <= 12000 || out.isEmpty {
                return CodeToolOutcome(ok: status == "ok" && exitCode == 0, json: json)
            }
            out = String(out.dropFirst(min(1000, out.count)))
            didCut = true
        }
    }
}

extension DeviceExecutor {
    func runCodeBuild(_ args: [String: Any]) async -> CodeToolOutcome {
        let rawPath = CodeArgs.string(args, "path")
        let repoIdText = CodeArgs.string(args, "repoId")
        let cmd = CodeArgs.string(args, "cmd").trimmingCharacters(in: .whitespacesAndNewlines)
        let timeoutSec = min(max(CodeArgs.int(args, "timeoutSec") ?? 600, 1), 1800)

        guard !cmd.isEmpty else {
            return CodeBuildJSON.encode(status: "error", exitCode: -1,
                                        message: "构建命令为空（cmd 不能为空）", output: "", truncated: false)
        }

        let canonical: String
        switch CodePath.resolveExistingDirectory(rawPath) {
        case .invalid(let message):
            return CodeBuildJSON.encode(status: "error", exitCode: -1, message: message,
                                        output: "", truncated: false)
        case .missing(let path):
            return CodeBuildJSON.encode(status: "missing", exitCode: -1,
                                        message: "本地目录不存在：\(path)", output: "", truncated: false)
        case .ok(let path):
            canonical = path
        }

        // 目录白名单 + (目录, 命令) 白名单：首次需要弹窗确认
        let dirAllowed = isDirectoryAllowed(canonical)
        let buildAllowed = isBuildAllowed(path: canonical, cmd: cmd)
        if !dirAllowed || !buildAllowed {
            if !askBuildCommand(path: canonical, cmd: cmd, repoIdText: repoIdText,
                                needsDirectory: !dirAllowed) {
                if !dirAllowed {
                    return CodeBuildJSON.encode(status: "denied", exitCode: -1,
                                                message: "本机已拒绝访问目录 \(canonical)",
                                                output: "", truncated: false)
                }
                return CodeBuildJSON.encode(status: "denied", exitCode: -1,
                                            message: "本机已拒绝执行构建命令：\(cmd)",
                                            output: "", truncated: false)
            }
            if !dirAllowed { allowDirectory(canonical) }
            if !buildAllowed { allowBuild(path: canonical, cmd: cmd) }
        }

        // 同一目录不允许并发构建
        if codeActiveBuilds.contains(canonical) {
            return CodeBuildJSON.encode(status: "error", exitCode: -1,
                                        message: "该目录已有构建正在执行，请稍后再试",
                                        output: "", truncated: false)
        }
        codeActiveBuilds.insert(canonical)
        defer { codeActiveBuilds.remove(canonical) }

        let result = await CodeShell.run(command: cmd, cwd: canonical, timeout: TimeInterval(timeoutSec))
        if let launchError = result.launchError {
            return CodeBuildJSON.encode(status: "error", exitCode: -1, message: launchError,
                                        output: "", truncated: false)
        }
        if result.timedOut {
            return CodeBuildJSON.encode(status: "error", exitCode: Int(result.exitCode),
                                        message: "编译超时（\(timeoutSec) 秒），已终止进程组",
                                        output: result.output, truncated: result.truncated)
        }
        let ok = result.exitCode == 0
        var message = ok ? "编译成功" : "编译失败（退出码 \(result.exitCode)）"
        if result.truncated { message += "；输出过长，仅保留末尾 8000 字符" }
        return CodeBuildJSON.encode(status: ok ? "ok" : "error", exitCode: Int(result.exitCode),
                                    message: message, output: result.output, truncated: result.truncated)
    }
}

// MARK: - ide.open：OpenIDEA 进程管理

final class OpenIDEASession {
    let process: Process
    let port: Int
    let token: String
    let url: String
    let logURL: URL
    let logHandle: FileHandle

    init(process: Process, port: Int, token: String, url: String, logURL: URL, logHandle: FileHandle) {
        self.process = process
        self.port = port
        self.token = token
        self.url = url
        self.logURL = logURL
        self.logHandle = logHandle
    }
}

struct OpenIDEALaunchError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

enum OpenIDEALauncher {
    /// 运行时（openidea-server + web/dist）优先从 app 包内读：
    ///   <App>/Contents/Resources/openidea/bin/openidea-server
    ///   <App>/Contents/Resources/openidea/web/dist
    /// 它跟着 RDWorkbench.app 一起安装/拷贝，不单独安装 OpenIDEA。
    /// RDWB_OPENIDEA_DIR 可覆盖（自动化测试/开发用）；老布局（Application Support）仅作兼容回退。
    static var baseDirectory: URL {
        let env = ProcessInfo.processInfo.environment["RDWB_OPENIDEA_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !env.isEmpty {
            return URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true)
        }
        if let res = Bundle.main.resourceURL {
            let bundled = res.appendingPathComponent("openidea", isDirectory: true)
            if FileManager.default.isExecutableFile(atPath: bundled.appendingPathComponent("bin/openidea-server").path) {
                return bundled
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/RDWorkbench_lw/openidea", isDirectory: true)
    }

    /// 可写状态（server-home / logs）：永远不写进 app 包（签名/只读）。
    static var dataDirectory: URL {
        let env = ProcessInfo.processInfo.environment["RDWB_OPENIDEA_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !env.isEmpty {
            return URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/RDWorkbench_lw/openidea-state", isDirectory: true)
    }

    static func serverBinary() -> URL? {
        let fm = FileManager.default
        let candidates = [
            baseDirectory.appendingPathComponent("bin/openidea-server"),
            baseDirectory.appendingPathComponent("openidea-server")
        ]
        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    /// 静态资源目录：优先 web/dist，其次 dist / web（含 index.html 的优先）。
    static func webDist() -> URL? {
        let fm = FileManager.default
        var dirs: [URL] = []
        for rel in ["web/dist", "dist", "web"] {
            let url = baseDirectory.appendingPathComponent(rel, isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                dirs.append(url)
            }
        }
        if let withIndex = dirs.first(where: { fm.fileExists(atPath: $0.appendingPathComponent("index.html").path) }) {
            return withIndex
        }
        return dirs.first
    }

    /// 每个项目一个独立 home（都在约定的 server-home 目录下，按 realpath 的 FNV-1a 哈希分桶），
    /// 避免多个项目共用一份 OpenIDEA 会话/索引状态。
    static func homeDirectory(for project: String) -> URL {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in project.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return dataDirectory.appendingPathComponent("server-home", isDirectory: true)
            .appendingPathComponent(String(hash, radix: 16), isDirectory: true)
    }

    static func freePort() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else { return nil }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getsockname(fd, sa, &len)
            }
        }
        guard nameResult == 0 else { return nil }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    static func isHealthy(port: Int, timeout: TimeInterval) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/health") else { return false }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        cfg.waitsForConnectivity = false
        cfg.connectionProxyDictionary = [:]
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.httpMethod = "GET"
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<300).contains(http.statusCode)
        } catch {
            return false
        }
    }

    static func waitHealthy(process: Process, port: Int, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !process.isRunning { return false }
            if await isHealthy(port: port, timeout: 2) { return true }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return false
    }

    static func readLogTail(_ url: URL, maxCharacters: Int) -> String {
        let text = CodeShell.readTail(path: url.path, maxCharacters: maxCharacters).text
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text
    }

    /// 启动一个 openidea-server --web 并等 /api/health 通过（最多 20 秒）。失败时清理进程。
    static func start(project: String) async throws -> OpenIDEASession {
        let fm = FileManager.default
        guard let binary = serverBinary() else {
            throw OpenIDEALaunchError("未找到 openidea-server（\(baseDirectory.appendingPathComponent("bin/openidea-server").path)）")
        }
        guard let dist = webDist() else {
            throw OpenIDEALaunchError("未找到 OpenIDEA Web 静态资源目录（web/dist 或 dist）")
        }
        let home = homeDirectory(for: project)
        let logsDir = dataDirectory.appendingPathComponent("logs", isDirectory: true)
        try? fm.createDirectory(at: home, withIntermediateDirectories: true)
        try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)

        guard let port = freePort() else {
            throw OpenIDEALaunchError("找不到可用的本地端口")
        }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let logURL = logsDir.appendingPathComponent("openidea-\(port).log")
        fm.createFile(atPath: logURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        guard let handle = try? FileHandle(forWritingTo: logURL) else {
            throw OpenIDEALaunchError("无法写日志文件：\(logURL.path)")
        }
        _ = try? handle.seekToEnd()

        let proc = Process()
        proc.executableURL = binary
        proc.arguments = ["--web", "--host", "127.0.0.1", "--port", "\(port)",
                          "--project", project, "--web-dir", dist.path,
                          "--home", home.path, "--token", token]
        proc.currentDirectoryURL = URL(fileURLWithPath: project, isDirectory: true)
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        proc.environment = env
        proc.standardOutput = handle
        proc.standardError = handle
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            try? handle.close()
            throw OpenIDEALaunchError("无法启动 openidea-server：\(error.localizedDescription)")
        }

        let healthy = await waitHealthy(process: proc, port: port, timeout: 20)
        if !healthy {
            let wasRunning = proc.isRunning
            let logTail = readLogTail(logURL, maxCharacters: 400)
            if wasRunning {
                proc.terminate()
                let deadline = Date().addingTimeInterval(3)
                while proc.isRunning && Date() < deadline {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
            }
            try? handle.close()
            let reason = wasRunning
                ? "健康检查超时（20 秒）"
                : "进程已退出（退出码 \(proc.terminationStatus)）"
            throw OpenIDEALaunchError(reason + (logTail.isEmpty ? "" : "：\(logTail)"))
        }

        let url = "http://127.0.0.1:\(port)/?token=\(token)"
        return OpenIDEASession(process: proc, port: port, token: token, url: url,
                               logURL: logURL, logHandle: handle)
    }
}

extension DeviceExecutor {
    func ideOKOutcome(url: String, port: Int, message: String) -> CodeToolOutcome {
        CodeToolOutcome(ok: true, json: CodeJSON.string([
            "status": "ok", "url": url, "port": port, "message": message
        ]))
    }

    /// 启动/安装失败统一前缀："OpenIDEA 未安装或启动失败：..."
    func ideStartFailureOutcome(_ detail: String) -> CodeToolOutcome {
        let message = detail.hasPrefix("OpenIDEA 未安装或启动失败")
            ? detail : "OpenIDEA 未安装或启动失败：\(detail)"
        return CodeToolOutcome(ok: false, json: CodeJSON.string(["status": "error", "message": message]))
    }

    @MainActor
    func cleanupIDESession(_ path: String) {
        guard let session = ideSessions.removeValue(forKey: path) else { return }
        if session.process.isRunning { session.process.terminate() }
        try? session.logHandle.close()
    }

    /// 退出 / 登出时收掉本进程拉起的 OpenIDEA 服务（并取消还在启动中的）。
    @MainActor
    func shutdownCodeTools() {
        for (_, task) in idePendingStarts { task.cancel() }
        idePendingStarts.removeAll()
        for (_, session) in ideSessions {
            if session.process.isRunning { session.process.terminate() }
            try? session.logHandle.close()
        }
        ideSessions.removeAll()
    }

    func runIDEOpen(_ args: [String: Any]) async -> CodeToolOutcome {
        let rawPath = CodeArgs.string(args, "path")
        let repoIdText = CodeArgs.string(args, "repoId")

        let canonical: String
        switch CodePath.resolveExistingDirectory(rawPath) {
        case .invalid(let message):
            return simpleErrorOutcome(message)
        case .missing(let path):
            return simpleErrorOutcome("本地目录不存在：\(path)", status: "missing")
        case .ok(let path):
            canonical = path
        }

        if !isDirectoryAllowed(canonical) {
            if !askDirectoryAccess(path: canonical, repoIdText: repoIdText,
                                   operation: "启动 OpenIDEA Web IDE 并打开该目录") {
                return simpleErrorOutcome("本机已拒绝访问目录 \(canonical)", status: "denied")
            }
            allowDirectory(canonical)
        }

        // 1) 已为该目录启动过且健康 → 复用记录里的 URL
        if let existing = ideSessions[canonical] {
            if existing.process.isRunning {
                let healthy = await OpenIDEALauncher.isHealthy(port: existing.port, timeout: 1.5)
                if healthy {
                    return ideOKOutcome(url: existing.url, port: existing.port, message: "OpenIDEA 已启动")
                }
            }
            cleanupIDESession(canonical)
        }

        // 2) 同目录正在启动 → 等同一个启动任务
        if let pending = idePendingStarts[canonical] {
            return await pending.value
        }

        let task = Task { @MainActor in await self.startIDEAndRecord(path: canonical) }
        idePendingStarts[canonical] = task
        let outcome = await task.value
        idePendingStarts[canonical] = nil
        return outcome
    }

    @MainActor
    func startIDEAndRecord(path: String) async -> CodeToolOutcome {
        do {
            let session = try await OpenIDEALauncher.start(project: path)
            if Task.isCancelled {
                if session.process.isRunning { session.process.terminate() }
                try? session.logHandle.close()
                return ideStartFailureOutcome("启动被取消")
            }
            ideSessions[path] = session
            return ideOKOutcome(url: session.url, port: session.port, message: "OpenIDEA 已启动")
        } catch {
            return ideStartFailureOutcome(error.localizedDescription)
        }
    }
}
