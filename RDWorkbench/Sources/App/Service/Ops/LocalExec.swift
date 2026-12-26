// MARK: - 本地能力（终端 / Python / 文件 / 网页）
//
// 这是给总管事与技能用的「本机操作」能力层：能跑 shell 命令、跑 Python 脚本、
// 读写文件、抓取网页。默认**关闭**，必须在「设置 → 本地 AI 能力」里显式打开，
// 因为一旦打开，模型就能碰你这台电脑——包括被邮件/网页内容诱导去做危险操作。
//
// 安全设计（改这里之前先读一遍）：
//   1. 总开关：meta.local_exec_enabled，默认 0。没开时所有动作直接返回「未开启」。
//   2. 分级：只读类（read_file / list_dir / fetch_url）开启后自动执行；
//      有副作用类（run_command / run_python / write_file）**必须进确认流程**——
//      界面出确认卡、飞书发确认卡（飞书即使开了「自动执行」也不放行这一类）。
//   3. 技能要执行本地动作，除了总开关，还要在技能库给该技能单独勾「允许本机执行」。
//   4. 每次执行都写 local_exec_log（动作、目标、退出码、耗时、输出摘要），可回查。
//   5. 执行有超时（默认 30s）、输出截断、环境变量清洗（不带 *KEY*/*TOKEN*/*SECRET* 进子进程）。
//
// 分层：Service/Ops 的执行器，只依赖 Foundation；配置读 meta（与 Mail/Agent 配置一致）。
// 维护注意：命令用 `/bin/bash -c`（不是 -lc，避免加载登录脚本）；PATH 显式补上 brew 目录，
// 否则从访达启动的应用跑不到用户装的工具。

import Foundation

/// 一次本地执行的结果（统一 stdout/stderr 合并、截断后的文本）
struct LocalExecResult {
    var ok: Bool = false
    var output: String = ""
    var exitCode: Int32 = 0
    var duration: TimeInterval = 0
    var truncated: Bool = false
    /// 启动失败 / 未开启 / 超时这类「没真正跑起来」的原因
    var error: String = ""

    var summary: String {
        if !error.isEmpty { return "❌ " + error }
        return ok ? "✅ 退出码 \(exitCode)（\(String(format: "%.1f", duration))s）"
                  : "⚠️ 退出码 \(exitCode)（\(String(format: "%.1f", duration))s）"
    }

    var text: String {
        if !error.isEmpty { return "❌ " + error }
        return output.isEmpty ? "（命令执行完成，无输出）" : output
    }
}

enum LocalExec {

    // MARK: 配置（meta 表，随备份走）

    struct Config {
        /// 总开关：默认关闭
        var enabled = false
        /// 是否允许 fetch_url 访问网络
        var allowNetwork = true
        /// 单次执行超时（秒）
        var timeoutSeconds = 30
        /// 命令/文件的默认根目录；空 = 用户主目录
        var root = ""
    }

    static let metaEnabled = "local_exec_enabled"
    static let metaNetwork = "local_exec_network"
    static let metaTimeout = "local_exec_timeout"
    static let metaRoot = "local_exec_root"

    nonisolated static func loadConfig() -> Config {
        let db = DB.shared
        var c = Config()
        c.enabled = (db.metaGet(metaEnabled) ?? "0") == "1"
        c.allowNetwork = (db.metaGet(metaNetwork) ?? "1") == "1"
        if let t = db.metaGet(metaTimeout).flatMap({ Int($0) }), t >= 3 { c.timeoutSeconds = min(t, 300) }
        c.root = db.metaGet(metaRoot) ?? ""
        return c
    }

    nonisolated static func saveConfig(_ c: Config) {
        let db = DB.shared
        db.metaSet(metaEnabled, c.enabled ? "1" : "0")
        db.metaSet(metaNetwork, c.allowNetwork ? "1" : "0")
        db.metaSet(metaTimeout, String(min(max(c.timeoutSeconds, 3), 300)))
        db.metaSet(metaRoot, c.root.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static var isEnabled: Bool { loadConfig().enabled }

    /// 默认工作目录：配置的根目录，否则用户主目录
    static func workRoot() -> String {
        let raw = loadConfig().root.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return NSHomeDirectory() }
        return expandPath(raw)
    }

    /// `~` / 相对路径 → 绝对路径（相对路径按 workRoot 解析）
    static func expandPath(_ path: String) -> String {
        var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if p == "~" { return NSHomeDirectory() }
        if p.hasPrefix("~/") { p = NSHomeDirectory() + String(p.dropFirst(1)) }
        if p.hasPrefix("/") { return (p as NSString).standardizingPath }
        return ((workRoot() as NSString).appendingPathComponent(p) as NSString).standardizingPath
    }

    // MARK: 终端命令

    /// 执行一条 shell 命令（走 /bin/bash -c）。需要确认的动作由调用方先确认再调这里。
    static func runShell(_ command: String, timeout: TimeInterval? = nil) async -> LocalExecResult {
        let cfg = loadConfig()
        guard cfg.enabled else { return failure("本地能力未开启：到「设置 → 本地 AI 能力」打开总开关") }
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return failure("命令为空") }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let r = blockingRun(executable: "/bin/bash",
                                    args: ["-c", cmd],
                                    cwd: workRoot(),
                                    timeout: timeout ?? TimeInterval(cfg.timeoutSeconds))
                continuation.resume(returning: r)
            }
        }
    }

    /// 执行一段 Python 代码（写临时文件再跑，避免 shell 转义问题；用完即删）
    static func runPython(_ code: String, timeout: TimeInterval? = nil) async -> LocalExecResult {
        let cfg = loadConfig()
        guard cfg.enabled else { return failure("本地能力未开启：到「设置 → 本地 AI 能力」打开总开关") }
        let src = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty else { return failure("Python 代码为空") }
        guard let py = pythonPath() else {
            return failure("找不到 Python3（可用 Homebrew 安装：brew install python）")
        }
        let tmp = NSTemporaryDirectory() + "rdworkbench-py-\(UUID().uuidString).py"
        do {
            try src.write(toFile: tmp, atomically: true, encoding: .utf8)
        } catch {
            return failure("写临时脚本失败：\(error.localizedDescription)")
        }
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let r = blockingRun(executable: py,
                                    args: [tmp],
                                    cwd: workRoot(),
                                    timeout: timeout ?? TimeInterval(cfg.timeoutSeconds))
                continuation.resume(returning: r)
            }
        }
    }

    /// 找一个可用的 python3：优先用户自己装的（brew），再退系统自带
    static func pythonPath() -> String? {
        let candidates = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3",
                          "/usr/bin/python3", "/usr/bin/python"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // MARK: 文件

    static func readFile(_ path: String, maxBytes: Int = 64 * 1024) -> LocalExecResult {
        guard isEnabled else { return failure("本地能力未开启：到「设置 → 本地 AI 能力」打开总开关") }
        let full = expandPath(path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: full, isDirectory: &isDir) else {
            return failure("文件不存在：\(full)")
        }
        if isDir.boolValue { return listDir(path) }

        let start = Date()
        var r = LocalExecResult()
        r.ok = true
        guard let handle = FileHandle(forReadingAtPath: full) else {
            return failure("没有读取权限：\(full)")
        }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxBytes + 1)) ?? Data()
        r.truncated = data.count > maxBytes
        let slice = data.prefix(maxBytes)
        if let text = String(data: slice, encoding: .utf8) {
            r.output = text
        } else {
            r.output = "（二进制文件，返回十六进制前 \(min(slice.count, 512)) 字节）\n"
                + slice.prefix(512).map { String(format: "%02x", $0) }.joined()
        }
        r.duration = Date().timeIntervalSince(start)
        return r
    }

    static func writeFile(_ path: String, content: String, append: Bool = false) -> LocalExecResult {
        guard isEnabled else { return failure("本地能力未开启：到「设置 → 本地 AI 能力」打开总开关") }
        let full = expandPath(path)
        let start = Date()
        var r = LocalExecResult()
        do {
            try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            if append, FileManager.default.fileExists(atPath: full) {
                let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: full))
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(content.utf8))
            } else {
                try content.write(toFile: full, atomically: true, encoding: .utf8)
            }
            r.ok = true
            r.exitCode = 0
            r.output = "✅ 已\(append ? "追加" : "写入") \(content.utf8.count) 字节：\(full)"
            r.duration = Date().timeIntervalSince(start)
        } catch {
            r.error = "写文件失败：\(error.localizedDescription)"
        }
        return r
    }

    static func listDir(_ path: String) -> LocalExecResult {
        guard isEnabled else { return failure("本地能力未开启：到「设置 → 本地 AI 能力」打开总开关") }
        let full = expandPath(path)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else {
            return failure("目录不存在：\(full)")
        }
        let start = Date()
        guard let names = try? fm.contentsOfDirectory(atPath: full) else {
            return failure("没有读取权限：\(full)")
        }
        var lines: [String] = []
        for name in names.sorted().prefix(200) {
            let p = (full as NSString).appendingPathComponent(name)
            var childDir: ObjCBool = false
            _ = fm.fileExists(atPath: p, isDirectory: &childDir)
            let attrs = try? fm.attributesOfItem(atPath: p)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let modified = (attrs?[.modificationDate] as? Date).map { DateUtil.fmt.string(from: $0) } ?? ""
            lines.append(childDir.boolValue
                ? "d  \(name)/  \(modified)"
                : "f  \(name)  \(size)B  \(modified)")
        }
        if names.count > 200 { lines.append("…（共 \(names.count) 项，只列前 200）") }
        if lines.isEmpty { lines.append("（空目录）") }
        var r = LocalExecResult()
        r.ok = true
        r.output = full + "\n" + lines.joined(separator: "\n")
        r.duration = Date().timeIntervalSince(start)
        return r
    }

    // MARK: 网页

    static func fetchURL(_ urlString: String, maxBytes: Int = 128 * 1024) async -> LocalExecResult {
        let cfg = loadConfig()
        guard cfg.enabled else { return failure("本地能力未开启：到「设置 → 本地 AI 能力」打开总开关") }
        guard cfg.allowNetwork else { return failure("联网抓取被关闭了（设置 → 本地 AI 能力）") }
        let raw = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return failure("只支持 http/https 链接：\(raw)")
        }
        let start = Date()
        var r = LocalExecResult()
        do {
            var req = URLRequest(url: url, timeoutInterval: 25)
            req.setValue("Mozilla/5.0 (Macintosh; RDWorkbench)", forHTTPHeaderField: "User-Agent")
            let (data, resp) = try await URLSession.shared.data(for: req)
            let http = resp as? HTTPURLResponse
            r.exitCode = Int32(http?.statusCode ?? 0)
            r.ok = (200...299).contains(http?.statusCode ?? 0)
            let mime = resp.mimeType ?? "application/octet-stream"
            let slice = data.prefix(maxBytes)
            r.truncated = data.count > maxBytes
            let head = "HTTP \(http?.statusCode ?? 0) · \(mime) · \(data.count) 字节\n\n"
            if mime.hasPrefix("text/") || mime.contains("json") || mime.contains("xml") || mime.contains("javascript") {
                r.output = head + (String(data: slice, encoding: .utf8) ?? "（解码失败）")
            } else {
                r.output = head + "（非文本内容，未解析正文）"
            }
        } catch {
            r.error = "抓取失败：\(error.localizedDescription)"
        }
        r.duration = Date().timeIntervalSince(start)
        return r
    }

    // MARK: - 进程执行（阻塞实现，跑在后台队列）

    static let maxOutputBytes = 48 * 1024

    private static func blockingRun(executable: String, args: [String], cwd: String,
                                    timeout: TimeInterval) -> LocalExecResult {
        var result = LocalExecResult()
        var env = ProcessInfo.processInfo.environment
        // 不把密钥类环境变量带进子进程（避免 AI 跑一条 printenv 就把凭据带出来）
        for key in env.keys where isSecretEnvKey(key) { env.removeValue(forKey: key) }
        // 从访达启动时 PATH 很窄，补上 brew / 用户目录
        let path = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + path
        env["HOME"] = NSHomeDirectory()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.environment = env
        let dir = expandPath(cwd)
        if FileManager.default.fileExists(atPath: dir) { process.currentDirectoryURL = URL(fileURLWithPath: dir) }

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let started = Date()
        do {
            try process.run()
        } catch {
            result.error = "启动失败：\(error.localizedDescription)"
            return result
        }

        let handle = pipe.fileHandleForReading
        let lock = NSLock()
        var data = Data()
        var truncated = false
        handle.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil; return }
            lock.lock()
            if data.count < maxOutputBytes {
                let room = maxOutputBytes - data.count
                data.append(chunk.prefix(room))
                if chunk.count > room { truncated = true }
            } else {
                truncated = true
            }
            lock.unlock()
        }

        var timedOut = false
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            timedOut = true
            process.terminate()
            Thread.sleep(forTimeInterval: 0.2)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
        Thread.sleep(forTimeInterval: 0.1)
        handle.readabilityHandler = nil
        if let rest = try? handle.readToEnd(), !rest.isEmpty {
            lock.lock()
            if data.count < maxOutputBytes {
                data.append(rest.prefix(maxOutputBytes - data.count))
            }
            lock.unlock()
        }

        var text = String(decoding: data, as: UTF8.self)
        text = sanitizeANSI(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if timedOut {
            text += "\n⏱ 命令超时（\(Int(timeout))s），已中断"
        }
        result.output = text
        result.exitCode = process.terminationStatus
        result.duration = Date().timeIntervalSince(started)
        result.truncated = truncated
        result.ok = !timedOut && process.terminationStatus == 0
        if !timedOut, process.terminationStatus != 0, text.isEmpty {
            result.output = "（命令退出码 \(process.terminationStatus)，无输出）"
        }
        return result
    }

    private static func isSecretEnvKey(_ key: String) -> Bool {
        let k = key.uppercased()
        return k.contains("KEY") || k.contains("TOKEN") || k.contains("SECRET")
            || k.contains("PASSWORD") || k.contains("CREDENTIAL")
    }

    private static func sanitizeANSI(_ s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "\u{001B}\\[[0-9;?]*[a-zA-Z]") else { return s }
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        return re.stringByReplacingMatches(in: s, range: range, withTemplate: "")
    }

    private static func failure(_ why: String) -> LocalExecResult {
        var r = LocalExecResult()
        r.error = why
        return r
    }
}
