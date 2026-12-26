import Foundation
import Darwin

// MARK: - 持久 SSH 会话（PTY 交互式终端）
//
// 与一次性命令执行（SSHClient）不同：这里维持一条长连接的交互式 shell，
// 一次登录后 cd / 别名 / 环境变量在会话内持续生效，行为与真实终端一致。
// 实现：openpty 分配本地伪终端 → posix_spawn 启动 /usr/bin/ssh -tt →
//       父进程读写 master 端，远端拿到完整交互式 pty。

final class SSHSession {

    enum State: Equatable {
        case connecting
        case connected
        case closed(String)   // 附带结束原因
    }

    private var masterFD: Int32 = -1
    private var slaveFD: Int32 = -1
    private var pid: pid_t = 0
    private var started = false
    private var userTerminated = false
    private var current: State = .connecting

    /// 输出回调（主线程调用，参数为转义序列清理后的增量文本）
    var onOutput: ((String) -> Void)?
    /// 状态变化回调（主线程调用）
    var onState: ((State) -> Void)?

    var state: State { current }

    var isAlive: Bool {
        if case .closed = current { return false }
        return masterFD >= 0
    }

    // MARK: 启动

    func start(server: ServerItem) {
        guard !started else { return }
        started = true
        guard !server.host.isEmpty else {
            finish("未配置服务器地址")
            return
        }

        // 密码认证：askpass 临时文件，认证完成后即删
        var env = ProcessInfo.processInfo.environment
        var cleanup: [String] = []
        if !server.password.isEmpty {
            let fm = FileManager.default
            let passFile = NSTemporaryDirectory() + "ops-pass-\(UUID().uuidString)"
            let scriptFile = NSTemporaryDirectory() + "ops-askpass-\(UUID().uuidString).sh"
            try? server.password.write(toFile: passFile, atomically: true, encoding: .utf8)
            try? "#!/bin/sh\ncat '\(passFile)'\n".write(toFile: scriptFile, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: passFile)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptFile)
            env["SSH_ASKPASS"] = scriptFile
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["DISPLAY"] = env["DISPLAY"] ?? ":0"
            cleanup = [passFile, scriptFile]
        }
        env["TERM"] = "xterm-256color"

        var args = ["/usr/bin/ssh", "-tt",
                    "-o", "StrictHostKeyChecking=accept-new",
                    "-o", "ConnectTimeout=8",
                    "-o", "ServerAliveInterval=10",
                    "-o", "ServerAliveCountMax=3"]
        if !server.password.isEmpty {
            args += ["-o", "PubkeyAuthentication=no",
                     "-o", "PreferredAuthentications=password,keyboard-interactive",
                     "-o", "NumberOfPasswordPrompts=1"]
        } else {
            let key = SSHKeyStore.resolve(server)
            if let kp = key.path {
                args += ["-i", kp, "-o", "IdentitiesOnly=yes"]
                if let tmp = key.temp { cleanup.append(tmp) }
            }
            args += ["-o", "BatchMode=yes"]
        }
        args += ["-p", "\(server.port)", "\(server.user)@\(server.host)"]

        // 本地伪终端：ssh 启动时会同步窗口尺寸到远端 pty
        var ws = winsize(ws_row: 44, ws_col: 160, ws_xpixel: 0, ws_ypixel: 0)
        var m: Int32 = -1, s: Int32 = -1
        guard openpty(&m, &s, nil, nil, &ws) == 0 else {
            finish("无法创建本地伪终端")
            return
        }
        masterFD = m
        slaveFD = s

        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_adddup2(&actions, slaveFD, 0)
        posix_spawn_file_actions_adddup2(&actions, slaveFD, 1)
        posix_spawn_file_actions_adddup2(&actions, slaveFD, 2)
        posix_spawn_file_actions_addclose(&actions, slaveFD)
        posix_spawn_file_actions_addclose(&actions, masterFD)

        var attr: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attr)
        var mask: sigset_t = 0
        sigemptyset(&mask)
        posix_spawnattr_setsigmask(&attr, &mask)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSID))

        var cArgs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        cArgs.append(nil)
        var cEnv: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") }
        cEnv.append(nil)

        var child: pid_t = 0
        let rc = cArgs.withUnsafeBufferPointer { argv in
            cEnv.withUnsafeBufferPointer { envp in
                posix_spawn(&child, "/usr/bin/ssh", &actions, &attr,
                            argv.baseAddress!, envp.baseAddress!)
            }
        }
        posix_spawn_file_actions_destroy(&actions)
        posix_spawnattr_destroy(&attr)
        for p in cArgs where p != nil { free(p) }
        for p in cEnv where p != nil { free(p) }

        close(slaveFD)          // 父进程只保留 master
        slaveFD = -1

        if rc != 0 {
            close(masterFD)
            masterFD = -1
            finish("无法启动 ssh（errno \(rc)）")
            return
        }
        pid = child

        if !cleanup.isEmpty {
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                for f in cleanup { try? FileManager.default.removeItem(atPath: f) }
            }
        }

        // 读循环：master → 转义清理 → 主线程回调
        let fd = masterFD
        Thread.detachNewThread { [weak self] in
            var buf = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = read(fd, &buf, buf.count)
                if n <= 0 { break }
                let text = self?.ingest(Data(buf[0..<n])) ?? ""
                if !text.isEmpty {
                    DispatchQueue.main.async { self?.onOutput?(text) }
                }
                if self?.current == .connecting {
                    self?.current = .connected
                    DispatchQueue.main.async { self?.onState?(.connected) }
                }
            }
            var status: Int32 = 0
            waitpid(self?.pid ?? 0, &status, 0)
            // ssh 已退出，此时才安全关闭 master
            if self?.masterFD ?? -1 >= 0 {
                let fd2 = self!.masterFD
                self?.masterFD = -1
                close(fd2)
            }
            let code = status >> 8
            let terminated = self?.userTerminated ?? false
            let reason: String
            if terminated {
                reason = "已断开连接"
            } else if code == 0 {
                reason = "会话已结束"
            } else if code == 255 {
                reason = "连接失败（网络不通 / 端口错误 / 认证失败）"
            } else {
                reason = "远端退出（exit \(code)）"
            }
            self?.finish(reason)
        }
    }

    // MARK: 输入

    func send(_ text: String) {
        guard masterFD >= 0 else { return }
        let d = Data(text.utf8)
        d.withUnsafeBytes { raw in
            guard var ptr = raw.baseAddress else { return }
            var remain = raw.count
            while remain > 0 {
                let n = write(masterFD, ptr, remain)
                if n <= 0 { break }
                ptr += n
                remain -= n
            }
        }
    }

    /// Ctrl+C 中断当前命令
    func sendInterrupt() {
        send("\u{03}")
    }

    /// 断开会话
    /// 注意：不能在别的线程直接 close(master)——读线程阻塞在 read() 时
    /// 跨线程关闭 pty master 会永久挂起。这里只向 ssh 发 SIGHUP，
    /// ssh 退出 → slave 端关闭 → read 返回 → 由读线程统一收尾。
    func terminate() {
        guard pid > 0 else { return }
        userTerminated = true
        kill(pid, SIGHUP)
    }

    // MARK: 收尾

    private func finish(_ reason: String) {
        current = .closed(reason)
        if masterFD >= 0 { close(masterFD); masterFD = -1 }
        DispatchQueue.main.async { [weak self] in
            self?.onState?(.closed(reason))
        }
    }

    // MARK: 流式解码 + 转义序列清理

    private var pendingBytes = Data()   // 处理 UTF-8 多字节字符跨包
    private var carry = ""              // 处理 ANSI 转义序列跨包

    private func ingest(_ chunk: Data) -> String {
        let text = decode(chunk)
        if text.isEmpty { return "" }

        var s = carry + text
        carry = ""
        // 结尾若是未完成的 ESC 序列，扣住等下一个包
        if let idx = s.lastIndex(of: "\u{1B}") {
            let tail = String(s[idx...])
            if !escapeComplete(tail) {
                carry = tail
                s = String(s[..<idx])
            }
        }
        return Self.sanitize(s)
    }

    private func decode(_ chunk: Data) -> String {
        pendingBytes.append(chunk)
        var end = pendingBytes.count
        // 检查末尾是否有不完整的多字节序列（最多回看 4 字节）
        if let n = Self.trailingIncompleteCount(pendingBytes) {
            end = pendingBytes.count - n
        }
        let s = String(decoding: pendingBytes.prefix(end), as: UTF8.self)
        pendingBytes.removeFirst(end)
        return s
    }

    /// 返回末尾不完整 UTF-8 序列的字节数（0/nil 表示完整）
    private static func trailingIncompleteCount(_ data: Data) -> Int? {
        let count = data.count
        guard count > 0 else { return nil }
        for back in 1...min(4, count) {
            let b = data[data.index(data.endIndex, offsetBy: -back)]
            if b & 0xC0 == 0x80 { continue }        // 续字节，继续往前找首字节
            let need: Int
            if b < 0x80 { need = 1 }
            else if b >= 0xF0 { need = 4 }
            else if b >= 0xE0 { need = 3 }
            else { need = 2 }
            return need > back ? back : nil          // 首字节所需长度 > 已有 → 不完整
        }
        return nil                                    // 全是续字节：视为完整（异常序列）
    }

    private func escapeComplete(_ tail: String) -> Bool {
        let bytes = Array(tail.utf8)
        guard bytes.count >= 2 else { return false }
        if bytes[1] == UInt8(ascii: "[") {
            // CSI 以 0x40-0x7E 的 final byte 结束
            guard let last = bytes.last else { return false }
            return last >= 0x40 && last <= 0x7E
        }
        if bytes[1] == UInt8(ascii: "]") {
            return tail.contains("\u{07}") || (bytes.count >= 3
                && bytes[bytes.count - 2] == 0x1B && bytes[bytes.count - 1] == UInt8(ascii: "\\"))
        }
        return true
    }

    /// 清理 ANSI 控制序列，输出转为日志式文本
    static func sanitize(_ s: String) -> String {
        var out = s
        let patterns = [
            "\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)",           // OSC（窗口标题等）
            "\u{1B}\\[[0-9;:?<=>!\"'$%&*+\\-./]*[@-~]",               // CSI
            "\u{1B}[()#][0-9A-Za-z]",                                 // 字符集切换
            "\u{1B}[A-Za-z0-9=><78M]",                                // 其余单字符序列
        ]
        for p in patterns {
            if let re = try? NSRegularExpression(pattern: p) {
                let range = NSRange(out.startIndex..<out.endIndex, in: out)
                out = re.stringByReplacingMatches(in: out, range: range, withTemplate: "")
            }
        }
        out = out.replacingOccurrences(of: "\u{07}", with: "")
        out = out.replacingOccurrences(of: "\u{08}", with: "")
        out = out.replacingOccurrences(of: "\r\n", with: "\n")
        out = out.replacingOccurrences(of: "\r", with: "\n")
        return out
    }
}
