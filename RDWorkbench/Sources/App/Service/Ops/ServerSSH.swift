import Foundation

// MARK: - SSH 执行器
//
// 走系统自带的 /usr/bin/ssh（密钥 / ssh-agent 认证），不引第三方依赖。
// 逐条命令执行，输出回写到终端面板；交互式全屏程序（vim / top）不在支持范围内。

struct SSHOutcome {
    var output: String
    var exitCode: Int32
    var duration: TimeInterval
    var timedOut: Bool = false
}

/// 私钥内容落盘：SSH 只认文件，所以把粘贴的私钥写成 0600 临时文件，用完即删
enum SSHKeyStore {
    static func materialize(_ key: String) -> String? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("PRIVATE KEY") else { return nil }
        let path = NSTemporaryDirectory() + "ops-key-\(UUID().uuidString)"
        var content = trimmed
        if !content.hasSuffix("\n") { content += "\n" }
        guard (try? content.write(toFile: path, atomically: true, encoding: .utf8)) != nil else { return nil }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        return path
    }

    /// 解析本次连接该用哪个私钥文件（优先私钥内容，其次私钥路径）
    static func resolve(_ server: ServerItem) -> (path: String?, temp: String?) {
        if !server.privateKey.isEmpty, let p = materialize(server.privateKey) {
            return (p, p)
        }
        if !server.identity.isEmpty {
            return ((server.identity as NSString).expandingTildeInPath, nil)
        }
        return (nil, nil)
    }
}

/// 一次连接的认证方案（ssh / scp / sftp 共用）：参数、环境、用完要删的临时文件
struct SSHAuthPlan {
    var args: [String] = []
    var env: [String: String] = [:]
    var cleanup: [String] = []
    var usesPassword: Bool = false
}

enum SSHClient {

    /// 组装认证参数：密码 → SSH_ASKPASS 喂；私钥内容 → 0600 临时文件；私钥路径 → 直接用
    static func authPlan(_ server: ServerItem) -> SSHAuthPlan {
        var plan = SSHAuthPlan()
        plan.args = ["-o", "StrictHostKeyChecking=accept-new",
                     "-o", "ConnectTimeout=6",
                     "-o", "ServerAliveInterval=5"]

        if !server.password.isEmpty {
            plan.usesPassword = true
            plan.args += ["-o", "PubkeyAuthentication=no",
                          "-o", "PreferredAuthentications=password,keyboard-interactive",
                          "-o", "NumberOfPasswordPrompts=1"]
            let fm = FileManager.default
            let passFile = NSTemporaryDirectory() + "ops-pass-\(UUID().uuidString)"
            let scriptFile = NSTemporaryDirectory() + "ops-askpass-\(UUID().uuidString).sh"
            try? server.password.write(toFile: passFile, atomically: true, encoding: .utf8)
            try? "#!/bin/sh\ncat '\(passFile)'\n".write(toFile: scriptFile, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passFile)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptFile)
            plan.cleanup = [passFile, scriptFile]
            var env = ProcessInfo.processInfo.environment
            env["SSH_ASKPASS"] = scriptFile
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["DISPLAY"] = env["DISPLAY"] ?? ":0"
            plan.env = env
        } else {
            let key = SSHKeyStore.resolve(server)
            if let kp = key.path {
                plan.args += ["-i", kp, "-o", "IdentitiesOnly=yes"]
                if let tmp = key.temp { plan.cleanup.append(tmp) }
            }
            plan.args += ["-o", "BatchMode=yes"]
        }
        return plan
    }

    static func run(_ server: ServerItem, command: String, timeout: TimeInterval = 25) async -> SSHOutcome {
        await withCheckedContinuation { (cont: CheckedContinuation<SSHOutcome, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: blockingRun(server, command, timeout))
            }
        }
    }

    /// 手动测试连接：只有用户点「测试连接」（或打开终端）时才会调用，不做定时探测
    static func testConnect(_ server: ServerItem) async -> String {
        let r = await run(server, command: "echo __OPS_OK__", timeout: 12)
        if r.output.contains("__OPS_OK__") { return "可连接" }
        return "连接失败"
    }

    private static func blockingRun(_ server: ServerItem, _ command: String, _ timeout: TimeInterval) -> SSHOutcome {
        guard !server.host.isEmpty else {
            return SSHOutcome(output: "未配置服务器地址", exitCode: -1, duration: 0)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")

        let plan = authPlan(server)
        let usePassword = plan.usesPassword
        // 临时凭据文件（密码 / askpass 脚本 / 私钥）必须在所有退出路径都清掉，
        // 包括 p.run() 抛错的提前 return。统一交给 defer。
        defer { for f in plan.cleanup { try? FileManager.default.removeItem(atPath: f) } }
        var args = ["-p", "\(server.port)"] + plan.args
        args += ["\(server.user)@\(server.host)", command]
        p.arguments = args

        // 密码经临时文件传递（避免 shell 转义问题），用完即删
        if usePassword {
            p.environment = plan.env
            p.standardInput = FileHandle.nullDevice
        }

        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe

        let start = Date()
        do {
            try p.run()
        } catch {
            return SSHOutcome(output: "无法启动 ssh：\(error.localizedDescription)", exitCode: -1, duration: 0)
        }

        let fh = pipe.fileHandleForReading
        var data = Data()
        let lock = NSLock()
        fh.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil; return }
            lock.lock(); data.append(chunk); lock.unlock()
        }

        var timedOut = false
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if p.isRunning {
            timedOut = true
            p.terminate()
        }
        p.waitUntilExit()
        Thread.sleep(forTimeInterval: 0.15)
        fh.readabilityHandler = nil
        if let rest = try? fh.readToEnd(), !rest.isEmpty {
            lock.lock(); data.append(rest); lock.unlock()
        }

        var text = String(decoding: data, as: UTF8.self)
        text = sanitize(text)
        if text.isEmpty {
            if timedOut {
                text = "命令超时（\(Int(timeout))s），连接已中断"
            } else if p.terminationStatus == 5 {
                text = usePassword
                    ? "认证失败（Permission denied）：请检查登录用户与密码是否正确"
                    : "认证失败（Permission denied）：请检查公钥是否已部署到目标机 ~/.ssh/authorized_keys"
            } else {
                text = "ssh 退出码 \(p.terminationStatus)，未取得输出。请确认：主机可达、端口正确、账号有权限"
            }
        }
        return SSHOutcome(output: text, exitCode: p.terminationStatus, duration: Date().timeIntervalSince(start), timedOut: timedOut)
    }

    /// 去掉 ANSI 控制序列，避免终端面板出现乱码
    private static func sanitize(_ s: String) -> String {
        var out = s
        if let re = try? NSRegularExpression(pattern: "\u{001B}\\[[0-9;?]*[a-zA-Z]") {
            let range = NSRange(out.startIndex..<out.endIndex, in: out)
            out = re.stringByReplacingMatches(in: out, range: range, withTemplate: "")
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

