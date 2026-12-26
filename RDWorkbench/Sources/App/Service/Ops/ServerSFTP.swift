import Foundation

// MARK: - SFTP（文件浏览 / 上传 / 下载）
//
// 复用 /usr/bin/ssh 与 /usr/bin/scp，认证方式与终端完全一致（密码走 SSH_ASKPASS，私钥落临时文件）。
// 列目录优先用远端 `find -printf`（制表符分隔、带空格的文件名也不会串行），老系统退回 `ls -la` 解析。

struct RemoteEntry: Identifiable, Hashable {
    var name: String
    var isDir: Bool = false
    var isLink: Bool = false
    var size: Int64 = 0
    var perms: String = ""
    var modified: String = ""
    var owner: String = ""

    var id: String { name }
    /// 人类可读大小
    var sizeText: String {
        if isDir { return "—" }
        let units = ["B", "K", "M", "G", "T"]
        var v = Double(size)
        var i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return i == 0 ? "\(size) B" : String(format: "%.1f %@", v, units[i])
    }
}

enum SFTPError: LocalizedError {
    case failed(String)
    var errorDescription: String? {
        if case .failed(let m) = self { return m }
        return "SFTP 操作失败"
    }
}

enum ServerSFTP {

    // MARK: 目录浏览

    /// 返回 (解析后的绝对路径, 条目)
    static func list(_ server: ServerItem, path: String) async throws -> (path: String, entries: [RemoteEntry]) {
        let resolved = try await resolve(server, path: path)
        let q = shellQuote(resolved)

        // 首选：GNU find（%f 只出文件名，字段用制表符分隔，空格/中文都安全）
        let findCmd = "cd \(q) && find . -maxdepth 1 -mindepth 1 -printf '%y\\t%s\\t%M\\t%TY-%Tm-%Td %TH:%TM\\t%u\\t%f\\n' 2>/dev/null"
        let out = try await ssh(server, findCmd)
        var entries = parseFind(out)
        if entries.isEmpty {
            // 退回：BusyBox / BSD 的 ls
            let ls = try await ssh(server, "cd \(q) && LC_ALL=C ls -la")
            entries = parseLS(ls)
        }
        entries.sort { a, b in
            if a.isDir != b.isDir { return a.isDir }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return (resolved, entries)
    }

    /// 解析 ~ / 相对路径 → 绝度路径
    static func resolve(_ server: ServerItem, path: String) async throws -> String {
        let raw = path.isEmpty ? "~" : path
        let out = try await ssh(server, "cd \(cdTarget(raw)) && pwd")
        let first = out.split(separator: "\n").last.map(String.init) ?? ""
        guard first.hasPrefix("/") else {
            throw SFTPError.failed("目录不可访问：\(raw)")
        }
        return first
    }

    // MARK: 上传 / 下载

    /// 上传本地文件（或整个目录）到远端目录
    @discardableResult
    static func upload(_ server: ServerItem, local: URL, toRemoteDir dir: String) async throws -> Int64 {
        var args = ["-P", "\(server.port)"]
        var plan = SSHClient.authPlan(server)
        defer { plan.cleanup.forEach { try? FileManager.default.removeItem(atPath: $0) } }
        args += plan.args
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: local.path, isDirectory: &isDir)
        guard exists else { throw SFTPError.failed("本地文件不存在：\(local.lastPathComponent)") }
        if isDir.boolValue { args.append("-r") }
        args += [local.path, "\(server.user)@\(server.host):\(dir)"]
        _ = try run("/usr/bin/scp", args, env: plan.env, timeout: 600)
        return byteSize(local)
    }

    /// 下载远端文件到本地路径
    /// - Parameters:
    ///   - total: 远端文件字节数（调用方从目录列表拿到，用于决定是否取进度）
    ///   - progress: 传输过程中回调本地已落盘字节数
    @discardableResult
    static func download(_ server: ServerItem, remote: String, to local: URL,
                         total: Int64 = 0,
                         progress: (@Sendable (Int64) -> Void)? = nil) async throws -> Int64 {
        var plan = SSHClient.authPlan(server)
        defer { plan.cleanup.forEach { try? FileManager.default.removeItem(atPath: $0) } }
        let args = ["-P", "\(server.port)"] + plan.args
            + ["\(server.user)@\(server.host):\(remote)", local.path]

        var tick: (() -> Void)?
        if let progress {
            tick = {
                let attrs = try? FileManager.default.attributesOfItem(atPath: local.path)
                progress((attrs?[.size] as? NSNumber)?.int64Value ?? 0)
            }
        }

        // 大文件先试 legacy 协议（-O）：它直接写目标文件，能取到真实进度；
        // 服务端不支持或远端文件名含特殊字符时自动退回默认协议（无进度但一定能传）。
        if let tick, total > 1_000_000 {
            let fast = try run("/usr/bin/scp", ["-O"] + args, env: plan.env, timeout: 600, onTick: tick)
            if fast.code != 0 {
                try? FileManager.default.removeItem(at: local)
                let slow = try run("/usr/bin/scp", args, env: plan.env, timeout: 600)
                if slow.code != 0 {
                    throw SFTPError.failed(slow.err.isEmpty ? "传输失败（退出码 \(slow.code)）" : clean(slow.err))
                }
            }
        } else {
            let r = try run("/usr/bin/scp", args, env: plan.env, timeout: 600)
            if r.code != 0 {
                throw SFTPError.failed(r.err.isEmpty ? "传输失败（退出码 \(r.code)）" : clean(r.err))
            }
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: local.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// 远端新建目录 / 删除（文件管理用）
    static func makeDir(_ server: ServerItem, path: String) async throws {
        _ = try await ssh(server, "mkdir -p \(shellQuote(path))")
    }

    static func remove(_ server: ServerItem, path: String) async throws {
        _ = try await ssh(server, "rm -rf \(shellQuote(path))")
    }

    // MARK: 底层执行

    private static func ssh(_ server: ServerItem, _ command: String) async throws -> String {
        var args = ["-p", "\(server.port)"]
        var plan = SSHClient.authPlan(server)
        defer { plan.cleanup.forEach { try? FileManager.default.removeItem(atPath: $0) } }
        args += plan.args
        args += ["\(server.user)@\(server.host)", command]
        let r = try run("/usr/bin/ssh", args, env: plan.env, timeout: 60)
        if r.code != 0 && r.out.isEmpty {
            throw SFTPError.failed(r.err.isEmpty ? "ssh 退出码 \(r.code)" : clean(r.err))
        }
        if r.out.contains("Permission denied") || r.err.contains("Permission denied") {
            throw SFTPError.failed("认证失败：请检查登录用户、密码 / 私钥")
        }
        return r.out
    }

    private struct RunResult { var out: String; var err: String; var code: Int32 }

    private static func run(_ exe: String, _ args: [String], env: [String: String]?,
                            timeout: TimeInterval,
                            onTick: (() -> Void)? = nil) throws -> RunResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let env { p.environment = env }
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            throw SFTPError.failed("无法启动 \(exe)：\(error.localizedDescription)")
        }

        var outData = Data(), errData = Data()
        let lock = NSLock()
        outPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            lock.lock(); outData.append(d); lock.unlock()
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            lock.lock(); errData.append(d); lock.unlock()
        }

        let deadline = Date().addingTimeInterval(timeout)
        var ticks = 0
        while p.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            ticks += 1
            if ticks % 4 == 0 { onTick?() }
        }
        if p.isRunning { p.terminate() }
        p.waitUntilExit()
        Thread.sleep(forTimeInterval: 0.12)
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        if let rest = try? outPipe.fileHandleForReading.readToEnd(), !rest.isEmpty { outData.append(rest) }
        if let rest = try? errPipe.fileHandleForReading.readToEnd(), !rest.isEmpty { errData.append(rest) }

        return RunResult(out: String(decoding: outData, as: UTF8.self),
                         err: String(decoding: errData, as: UTF8.self),
                         code: p.terminationStatus)
    }

    // MARK: 解析

    private static func parseFind(_ text: String) -> [RemoteEntry] {
        var out: [RemoteEntry] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 6 else { continue }
            let type = String(f[0])
            var name = f[5...].joined(separator: "\t")
            if name == "." || name.isEmpty { continue }
            var isLink = false
            if type == "l" {
                isLink = true
                if let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
            }
            out.append(RemoteEntry(name: name,
                                   isDir: type == "d",
                                   isLink: isLink,
                                   size: Int64(f[1]) ?? 0,
                                   perms: String(f[2]),
                                   modified: String(f[3]),
                                   owner: String(f[4])))
        }
        return out
    }

    private static func parseLS(_ text: String) -> [RemoteEntry] {
        var out: [RemoteEntry] = []
        for line in text.split(separator: "\n") {
            let s = String(line)
            if s.hasPrefix("total") || s.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let parts = s.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 9, parts[0].count >= 10 else { continue }
            let perms = parts[0]
            var name = parts[8...].joined(separator: " ")
            var isLink = false
            if perms.hasPrefix("l") {
                isLink = true
                if let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
            }
            if name == "." || name == ".." || name.isEmpty { continue }
            out.append(RemoteEntry(name: name,
                                   isDir: perms.hasPrefix("d"),
                                   isLink: isLink,
                                   size: Int64(parts[4]) ?? 0,
                                   perms: perms,
                                   modified: parts[5...7].joined(separator: " "),
                                   owner: parts[2]))
        }
        return out
    }

    // MARK: 工具

    /// cd 的目标：`~` 必须不加引号才会展开
    static func cdTarget(_ path: String) -> String {
        let p = path.isEmpty ? "~" : path
        if p == "~" { return "~" }
        if p.hasPrefix("~/") { return "~/" + shellQuote(String(p.dropFirst(2))) }
        return shellQuote(p)
    }

    /// shell 单引号转义（远端命令用）
    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func clean(_ s: String) -> String {
        s.split(separator: "\n")
            .filter { !$0.contains("Authorized users only") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .joined(separator: "\n")
    }

    private static func byteSize(_ url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let v = try? url.resourceValues(forKeys: [.fileSizeKey])
            return Int64(v?.fileSize ?? 0)
        }
        var total: Int64 = 0
        if let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let f as URL in en {
                let v = try? f.resourceValues(forKeys: [.fileSizeKey])
                total += Int64(v?.fileSize ?? 0)
            }
        }
        return total
    }
}

