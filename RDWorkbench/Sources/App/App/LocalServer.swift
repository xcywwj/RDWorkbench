import Foundation
import Darwin
import Security

/// 本地单机版：app 启动时拉起内嵌的 Spring Boot 服务（JDK 21 裁剪运行时 + workbench-server.jar）。
/// 服务只监听 127.0.0.1，默认 18080。数据目录 = ~/Library/Application Support/RDWorkbench_lw/data。
final class LocalServer {
    static let shared = LocalServer()

    private var process: Process?
    private let portRange = 18080...18100
    private(set) var port: Int = 18080

    private var appSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("RDWorkbench_lw", isDirectory: true)
    }

    private var dataDir: URL { appSupport.appendingPathComponent("data", isDirectory: true) }

    private var baseURL: String { "http://127.0.0.1:\(port)" }

    func startIfNeeded() {
        // CLI 自检/命令行入口不启动服务（GUI 导航参数 --open-* / --hermes-* 仍算 GUI）。
        let args = CommandLine.arguments.dropFirst()
        if args.contains(where: { $0.hasPrefix("--") && !$0.hasPrefix("--open-") && !$0.hasPrefix("--hermes-") }) {
            return
        }
        guard Bundle.main.bundleIdentifier != nil else { return }

        // 已经有一个本地服务在跑（例如上一次 app 崩溃留下的）就先复用，避免起两份写同一个 SQLite。
        if let existing = firstRunningPort() {
            port = existing
            publishBaseURL()
            return
        }

        guard let freePort = firstFreePort() else {
            NSLog("LocalServer: no free port in \(portRange)")
            return
        }
        port = freePort
        publishBaseURL()

        let resourceURL = Bundle.main.resourceURL!
        let java = resourceURL.appendingPathComponent("jre/bin/java")
        let jar = resourceURL.appendingPathComponent("server/workbench-server.jar")
        guard FileManager.default.isExecutableFile(atPath: java.path),
              FileManager.default.fileExists(atPath: jar.path) else {
            NSLog("LocalServer: 内嵌服务端资源缺失（jre=\(java.path) jar=\(jar.path)）")
            return
        }

        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let logDir = appSupport.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        let logURL = logDir.appendingPathComponent("server.log")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        let logHandle = try? FileHandle(forWritingTo: logURL)
        _ = try? logHandle?.seekToEnd()

        let p = Process()
        p.executableURL = java
        p.arguments = ["--add-modules", "jdk.incubator.vector", "-jar", jar.path]
        var env = ProcessInfo.processInfo.environment
        env["WB_DATA_DIR"] = dataDir.path
        env["WB_PORT"] = String(port)
        env["WB_LOCAL_ENABLED"] = "true"
        env["WB_SECRET_KEY"] = loadOrCreateSecret()
        p.environment = env
        p.currentDirectoryURL = dataDir
        p.standardOutput = logHandle
        p.standardError = logHandle

        do {
            try p.launch()
            process = p
            NSLog("LocalServer: started java pid=\(p.processIdentifier) port=\(port)")
        } catch {
            NSLog("LocalServer: launch failed \(error.localizedDescription)")
        }
    }

    func stop() {
        // 只停自己拉起来的进程；复用的外部服务不归我们管。
        guard let p = process, p.isRunning else { return }
        p.terminate()
        process = nil
    }

    // MARK: - 端口 / 健康检查

    private func publishBaseURL() {
        let url = baseURL
        UserDefaults.standard.set(url, forKey: "remote.baseURL")
        UserDefaults.standard.set(url, forKey: "remote.baseURL.v2")
    }

    private func health(port: Int) -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/actuator/health") else { return false }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.6
        config.timeoutIntervalForResource = 0.8
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        session.dataTask(with: url) { data, response, _ in
            if let http = response as? HTTPURLResponse, http.statusCode == 200,
               let data, String(data: data, encoding: .utf8)?.contains("\"UP\"") == true {
                ok = true
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 1.0)
        return ok
    }

    private func firstRunningPort() -> Int? {
        for p in portRange where health(port: p) { return p }
        return nil
    }

    private func firstFreePort() -> Int? {
        for p in portRange where portIsFree(p) { return p }
        return nil
    }

    private func portIsFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bound == 0
    }

    // MARK: - 本地密钥（加密 AI Key / 邮箱密码用；每台机器一份，0600）

    private func loadOrCreateSecret() -> String {
        let path = appSupport.appendingPathComponent("server-secret.key")
        if let existing = try? String(contentsOf: path, encoding: .utf8) {
            let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 32 { return trimmed }
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let secret = Data(bytes).base64EncodedString()
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        FileManager.default.createFile(atPath: path.path, contents: Data(secret.utf8),
                                       attributes: [.posixPermissions: 0o600])
        return secret
    }
}
