import Foundation
import AppKit

// 设备执行器：客户端出站连服务端 /ws/device，注册本机、接收 tool.invoke、回传 tool.result。
// 白名单工具：echo / uptime（只读） + code.git / code.build / ide.open（本地确认后才执行，
// 实现见 DeviceCodeTools.swift：目录白名单、构建命令白名单、OpenIDEA 拉起）。
//
// 线程约定：本类整体 @MainActor；git / 构建 / 健康检查一律在后台任务里跑完再回主线程 send，
// 绝不能在这条主线程上同步等子进程（会把界面和 WebSocket 接收一起冻住）。

@MainActor
final class DeviceExecutor: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var deviceId = ""
    @Published private(set) var lastInvoke = ""

    private var task: URLSessionWebSocketTask?
    private var heartbeat: Task<Void, Never>?

    /// 设备 id 持久化 key：服务端 code_repo 记住这个 id，重启 App 后必须复用同一个，
    /// 否则已配置的仓库全部找不到设备。RDWB_DEVICE_ID 可覆盖（自动化测试用，不落盘）。
    private static let deviceIdKey = "deviceExecutor.deviceId"

    // MARK: 代码工具状态（DeviceCodeTools.swift 会读写；同模块跨文件，不能是 private）

    /// code-allowlist.json 的内存副本；nil = 尚未从磁盘加载
    var codeAllowlist: CodeAllowlist?
    /// 正在跑的构建（key = 规范化目录），同一目录不允许并发构建
    var codeActiveBuilds: Set<String> = []
    /// 已拉起的 OpenIDEA 会话（key = 规范化目录）；持有 Process 防止被 ARC 回收
    var ideSessions: [String: OpenIDEASession] = [:]
    /// 正在启动中的 OpenIDEA（同目录并发调用复用同一个启动任务）
    var idePendingStarts: [String: Task<CodeToolOutcome, Never>] = [:]

    init() {
        // 退出 App 时收掉本进程拉起的 OpenIDEA 服务，避免孤儿进程越积越多
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: nil) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.shutdownCodeTools() }
            }
        }
    }

    func start(baseURL: String, token: String) {
        guard task == nil, !token.isEmpty else { return }
        var components = URLComponents(string: baseURL.replacingOccurrences(of: "http", with: "ws") + "/ws/device")
        components?.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let url = components?.url else { return }

        deviceId = Self.resolveDeviceId()
        let socket = URLSession.shared.webSocketTask(with: url)
        socket.resume()
        task = socket

        send(["type": "register",
              "deviceId": deviceId,
              "name": "研发管理工作台",
              "clientType": "mac",
              "capabilities": ["echo", "uptime", "code.git", "code.build", "ide.open"]])
        connected = true
        receive(socket)

        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                await MainActor.run { self?.send(["type": "heartbeat"]) }
            }
        }
    }

    /// 取长期设备 id：环境变量 RDWB_DEVICE_ID 优先，其次 UserDefaults，首次生成并落盘。
    private static func resolveDeviceId() -> String {
        let env = ProcessInfo.processInfo.environment["RDWB_DEVICE_ID"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !env.isEmpty { return env }
        if let saved = UserDefaults.standard.string(forKey: deviceIdKey), !saved.isEmpty {
            return saved
        }
        let short = UUID().uuidString.prefix(6).lowercased()
        let id = "mac-workbench-\(short)"
        UserDefaults.standard.set(id, forKey: deviceIdKey)
        return id
    }

    func stop() {
        heartbeat?.cancel()
        heartbeat = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        connected = false
        shutdownCodeTools()
    }

    private func receive(_ socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text):
                        self.handle(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) { self.handle(text) }
                    @unknown default:
                        break
                    }
                    self.receive(socket)
                case .failure:
                    self.connected = false
                    self.task = nil
                }
            }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["type"] as? String == "tool.invoke" else { return }

        let jobId = obj["jobId"] as? Int64 ?? 0
        let tool = obj["tool"] as? String ?? ""
        lastInvoke = "\(tool) #\(jobId)"

        switch tool {
        case "echo":
            send(["type": "tool.result", "jobId": jobId, "ok": true, "output": "echo ok from \(deviceId)"])
        case "uptime":
            send(["type": "tool.result", "jobId": jobId, "ok": true,
                  "output": String(format: "uptime %.0f 秒", ProcessInfo.processInfo.systemUptime)])
        case "code.git", "code.build", "ide.open":
            // arguments 是 JSON 字符串（服务端协议 §4）；也兼容直接传对象。
            let args = Self.decodeArguments(obj["arguments"])
            Task { [weak self] in
                guard let self else { return }
                let outcome = await self.runCodeTool(tool: tool, arguments: args)
                self.send(["type": "tool.result", "jobId": jobId, "ok": outcome.ok,
                           "output": Self.clampOutput(outcome.json)])
            }
        default:
            send(["type": "tool.result", "jobId": jobId, "ok": false,
                  "output": "unsupported tool: \(tool)（当前白名单只有 echo/uptime/code.git/code.build/ide.open）"])
        }
    }

    /// 解析 tool.invoke 的 arguments：协议约定为 JSON 字符串，容错处理空值 / 已解析对象。
    nonisolated static func decodeArguments(_ raw: Any?) -> [String: Any] {
        if let text = raw as? String, !text.isEmpty,
           let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        if let obj = raw as? [String: Any] { return obj }
        return [:]
    }

    /// tool.result 的 output 上限 12000 字符（服务端对 code.* 已放大存储上限）。
    nonisolated static func clampOutput(_ text: String) -> String {
        guard text.count > 12000 else { return text }
        return String(text.prefix(11900)) + "\n…（已截断）"
    }

    private func send(_ obj: [String: Any]) {
        guard let task,
              let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }
}
