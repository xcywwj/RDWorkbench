import Foundation
import SwiftUI

// MARK: - 飞书通道（长连接 WebSocket）
//
// 对接方式：飞书开放平台「事件与回调 → 长连接」模式（官方 Swift 无 SDK，
// 本文件按官方 SDK 的线路自行实现）：
//   1. POST /callback/ws/endpoint（AppID/AppSecret）→ 拿到一次性 wss 地址与 ClientConfig
//   2. 连接 wss；之后所有帧都是 pbbp2.Frame（protobuf 二进制）
//   3. 客户端每 PingInterval 秒发 CONTROL 帧（type=ping）；服务端回 pong（可能携带新配置）
//   4. DATA 帧承载事件/卡片回调（headers 带 message_id/sum/seq/type），处理完必须原样回帧
//      （payload 换成 {"code":200}），否则飞书会判定处理失败并重推
//   5. 断线后重新走 endpoint 获取新地址重连（带随机抖动，参数来自 ClientConfig）
//
// 业务：im.message.receive_v1（p2p 单聊 + 群里@机器人）→ 总管事引擎（AgentEngine）
// → 回复发回飞书（reply 接口）。每个飞书会话映射到工作台的一个聊天会话，
// 历史上下文互通，首页会话列表里能看到飞书对话。
//
// 前置条件（飞书开放平台）：
//   - 开启机器人能力；订阅事件「接收消息 im.message.receive_v1」（长连接方式）
//   - 权限：接收消息类已够；回复消息需要「获取与发送单聊、群组消息」
//     （im:message:send_as_bot / im:message），没开通时发消息会报权限错误


// MARK: - 服务主体

@MainActor
final class FeishuService: ObservableObject {
    static let shared = FeishuService()

    enum ConnState: Equatable {
        case idle, connecting, connected, error(String)
    }

    @Published var state: ConnState = .idle
    @Published var lastMessageAt: Date?
    @Published var lastError = ""

    struct Config {
        var appId = ""
        var appSecret = ""
        var enabled = false
        /// 飞书通道里的写入类动作是否自动执行。
        /// 默认关闭：不点确认就落库的写操作风险太高（对话/邮件内容都可能诱导模型出动作），
        /// 关闭时写操作会发「确认卡」到会话里，手机点一下才执行。用户显式打开才生效。
        var autoConfirm = false
    }

    // MARK: 配置存取（meta 表，随备份走）

    nonisolated static func loadConfig() -> Config {
        let db = DB.shared
        var c = Config()
        c.appId = db.metaGet("feishu_app_id") ?? ""
        c.appSecret = db.metaGet("feishu_app_secret") ?? ""
        c.enabled = (db.metaGet("feishu_enabled") ?? "") == "1"
        c.autoConfirm = (db.metaGet("feishu_auto_confirm") ?? "0") == "1"
        return c
    }

    nonisolated static func saveConfig(_ c: Config) {
        let db = DB.shared
        db.metaSet("feishu_app_id", c.appId.trimmingCharacters(in: .whitespaces))
        db.metaSet("feishu_app_secret", c.appSecret.trimmingCharacters(in: .whitespaces))
        db.metaSet("feishu_enabled", c.enabled ? "1" : "0")
        db.metaSet("feishu_auto_confirm", c.autoConfirm ? "1" : "0")
    }

    // MARK: 连接状态

    private var urlSession: URLSession?
    private var task: URLSessionWebSocketTask?
    private var pingTimer: Timer?
    private var stopping = false
    private var running = false

    // ClientConfig（endpoint 下发，pong 可更新）
    private var serviceId: Int32 = 0
    private var pingInterval: TimeInterval = 120
    private var reconnectNonce: TimeInterval = 30
    private var reconnectCount = -1           // -1 = 无限重试
    private var reconnectInterval: TimeInterval = 120

    // 分片合包缓存：message_id -> [seq: data]，5 秒过期
    private var parts: [String: (buf: [Int: Data], at: Date)] = [:]
    private var tenantToken: (token: String, expiresAt: Date)?
    /// 心跳连续失败次数：连续 3 次（约 6 分钟）判为僵尸连接，主动重建
    private var pingFailures = 0
    /// 主动重连节流（15 秒内重复调用只算一次）
    private var lastForceReconnect = Date.distantPast
    /// 最近一次确认收到服务端帧的时间：重连后据此判断「断开多久」（睡眠后 receive 才报错，不能从报错时刻算）
    private var lastAliveAt: Date?
    /// 断线提示节流（5 分钟内不重复提示）
    private var lastOfflineNoticeAt = Date.distantPast
    /// 夜间静默结束后补发确认卡的节流（120 秒）
    var lastDeferredFlush = Date.distantPast
    /// 冒烟模式：只验证链路 + 打印事件，不真正处理业务
    var smokeMode = false
    /// 回声自检：收到消息立刻原样回复，并把飞书 API 结果打印出来（诊断收/发两端）
    var echoMode = false

    weak var storeRef: Store?   // internal：FeishuConfirm.swift 的确认卡也用它执行动作

    /// 飞书端「待确认」动作队列（内存态）：卡片按钮 value 里只放短 id
    var pendingActions: [String: FeishuPendingAction] = [:]

    private init() {}

    // MARK: 落盘日志（正常模式没有终端，出问题靠这份日志取证）
    // 路径：~/.rdworkbench_lw/logs/feishu.log

    nonisolated static func log(_ msg: String) {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".rdworkbench_lw/logs", isDirectory: true)
        // 日志里有聊天内容：目录 0700、文件 0600，别让同机其他账户读到
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let url = dir.appendingPathComponent("feishu.log")
        if !FileManager.default.fileExists(atPath: url.path) {
            _ = FileManager.default.createFile(atPath: url.path, contents: nil,
                                               attributes: [.posixPermissions: 0o600])
        }
        let df = DateFormatter(); df.dateFormat = "MM-dd HH:mm:ss.SSS"
        guard let data = "\(df.string(from: Date())) \(msg)\n".data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            h.seekToEndOfFile()
            h.write(data)
        } else {
            try? data.write(to: url)
        }
    }

    // MARK: 生命周期

    func startIfEnabled(store: Store) {
        let c = Self.loadConfig()
        guard c.enabled, !c.appId.isEmpty, !c.appSecret.isEmpty else { return }
        start(store: store)
    }

    func start(store: Store) {
        guard !running else { return }
        running = true
        stopping = false
        storeRef = store
        state = .connecting
        Self.log("start appId=\(Self.loadConfig().appId) autoConfirm=\(Self.loadConfig().autoConfirm)")
        Task { await connectLoop(first: true) }
    }

    func stop() {
        stopping = true
        running = false
        pingTimer?.invalidate(); pingTimer = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        urlSession?.invalidateAndCancel(); urlSession = nil
        state = .idle
    }

    /// 主动重建长连接（系统唤醒后 / 心跳连续失败时调用）。
    /// 只取消底层 WSS，让既有 receiveLoop 的错误分支走原来的重连逻辑——
    /// 不在这里另起一条连接，避免出现双连接抢事件。
    /// 15 秒内重复调用会被忽略（防止唤醒风暴）。
    func forceReconnect(reason: String) {
        guard Date().timeIntervalSince(lastForceReconnect) >= 15 else { return }
        lastForceReconnect = Date()
        if !running {
            if let store = storeRef { startIfEnabled(store: store) }
            return
        }
        Self.log("forceReconnect reason=\(reason) state=\(state)")
        pingFailures = 0
        task?.cancel(with: .goingAway, reason: nil)
    }

    private func connectLoop(first: Bool) async {
        var firstRetry = first
        while !stopping {
            do {
                try await connect()
                return
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                lastError = msg
                state = .error(msg)
                // 客户端类错误（凭证错误等）不无限重试
                if msg.contains("Invalid app") || msg.contains("凭证") || msg.contains("403") {
                    running = false
                    return
                }
                if firstRetry && reconnectNonce > 0 {
                    let nonce = Double.random(in: 0..<reconnectNonce)
                    try? await Task.sleep(nanoseconds: UInt64(nonce * 1_000_000_000))
                    firstRetry = false
                    continue
                }
                if reconnectCount >= 0 {
                    for _ in 0..<reconnectCount where !stopping {
                        try? await Task.sleep(nanoseconds: UInt64(reconnectInterval * 1_000_000_000))
                        if await tryConnectOnce() { return }
                    }
                    lastError = "重连 \(reconnectCount) 次仍未连上飞书网关"
                    state = .error(lastError)
                    running = false
                    return
                } else {
                    try? await Task.sleep(nanoseconds: UInt64(reconnectInterval * 1_000_000_000))
                    _ = await tryConnectOnce()
                }
            }
        }
    }

    private func tryConnectOnce() async -> Bool {
        var i = 0
        while !stopping {
            do { try await connect(); return true } catch {
                try? await Task.sleep(nanoseconds: UInt64(reconnectInterval * 1_000_000_000))
                i += 1
            }
        }
        return false
    }

    // MARK: 连接

    struct EndpointResp {
        var url = ""
        var code = -1
        var msg = ""
    }

    private func fetchEndpoint(appId: String, appSecret: String) async throws -> EndpointResp {
        var req = URLRequest(url: URL(string: "https://open.feishu.cn/callback/ws/endpoint")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("zh", forHTTPHeaderField: "locale")
        req.setValue("rd-workbench-swift/1.0", forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["AppID": appId, "AppSecret": appSecret])
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            throw NSError(domain: "feishu", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "endpoint 接口 HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)"])
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "feishu", code: -1, userInfo: [NSLocalizedDescriptionKey: "endpoint 响应解析失败"])
        }
        var out = EndpointResp()
        out.code = obj["code"] as? Int ?? -1
        out.msg = obj["msg"] as? String ?? ""
        if let d = obj["data"] as? [String: Any] {
            out.url = d["URL"] as? String ?? ""
            if let conf = d["ClientConfig"] as? [String: Any] {
                applyClientConfig(conf)
            }
        }
        return out
    }

    private func applyClientConfig(_ conf: [String: Any]) {
        if let v = conf["PingInterval"] as? Int, v > 0 { pingInterval = TimeInterval(v) }
        if let v = conf["ReconnectCount"] as? Int { reconnectCount = v }
        if let v = conf["ReconnectInterval"] as? Int, v > 0 { reconnectInterval = TimeInterval(v) }
        if let v = conf["ReconnectNonce"] as? Int, v >= 0 { reconnectNonce = TimeInterval(v) }
    }

    private func connect() async throws {
        let c = Self.loadConfig()
        guard !c.appId.isEmpty, !c.appSecret.isEmpty else {
            throw NSError(domain: "feishu", code: -1, userInfo: [NSLocalizedDescriptionKey: "飞书 App ID / App Secret 未配置"])
        }
        state = .connecting
        let ep = try await fetchEndpoint(appId: c.appId, appSecret: c.appSecret)
        guard ep.code == 0, let url = URL(string: ep.url) else {
            if echoMode { print("SMOKE_FEISHU endpoint fail code=\(ep.code) msg=\(ep.msg)") }
            throw NSError(domain: "feishu", code: ep.code,
                          userInfo: [NSLocalizedDescriptionKey: "获取连接端点失败：\(ep.msg)"])
        }
        if echoMode { print("SMOKE_FEISHU endpoint ok service_id=\(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "service_id" })?.value ?? "-")") }
        // 从 URL 里取 service_id（ping 帧要用）
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let sid = comps.queryItems?.first(where: { $0.name == "service_id" })?.value,
           let v = Int32(sid) {
            serviceId = v
        }

        let session = URLSession(configuration: .default)
        urlSession = session
        let ws = session.webSocketTask(with: url)
        task = ws
        ws.resume()

        // 真正连通性由第一帧/后续收发验证；起 ping 循环与接收循环
        startPingLoop()
        state = .connected
        lastError = ""
        Self.log("connected service_id=\(serviceId)")
        // 重连后判断断开了多久（用最后收到帧的时间，而不是报错时刻：睡眠时不会报错）
        let gap = lastAliveAt.map { Date().timeIntervalSince($0) } ?? 0
        lastAliveAt = Date()
        if Self.shouldNotifyOffline(gap: gap) { sendOfflineNotice(gap: gap) }
        await receiveLoop(ws)
    }

    private func startPingLoop() {
        pingTimer?.invalidate()
        let interval = max(10, pingInterval)
        pingTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sendPing() }
        }
        // 连上先立刻 ping 一次
        sendPing()
    }

    private func sendPing() {
        guard let task = task, !stopping else { return }
        var f = FSFrame()
        f.service = serviceId
        f.method = 0
        f.headers = [("type", "ping")]
        if echoMode { print("SMOKE_FEISHU ping send service=\(serviceId)") }
        task.send(.data(f.encoded())) { [weak self] err in
            Task { @MainActor in
                guard let self else { return }
                if let err {
                    self.lastError = "心跳发送失败：\(err.localizedDescription)"
                    self.pingFailures += 1
                    // 连续 3 次失败（约 6 分钟）说明连接已死但内核没报错：主动重建
                    if self.pingFailures >= 3 {
                        self.pingFailures = 0
                        self.forceReconnect(reason: "心跳连续失败 3 次")
                    }
                } else {
                    self.pingFailures = 0
                }
            }
        }
    }

    private func receiveLoop(_ ws: URLSessionWebSocketTask) async {
        while !stopping, task === ws {
            let msg: URLSessionWebSocketTask.Message
            do {
                msg = try await ws.receive()
            } catch {
                if stopping { return }
                lastError = "连接断开：\(error.localizedDescription)"
                Self.log("receive error: \(error.localizedDescription)")
                task = nil
                pingTimer?.invalidate(); pingTimer = nil
                urlSession?.invalidateAndCancel(); urlSession = nil
                if running {
                    state = .connecting
                    await connectLoop(first: true)
                }
                return
            }
            let data: Data
            switch msg {
            case .data(let d): data = d
            case .string(let s): data = Data(s.utf8)
            @unknown default: continue
            }
            lastAliveAt = Date()
            handleFrameData(data)
        }
    }

    // MARK: 断线提示

    /// 断线多久才值得提示（30 分钟）。纯函数，单测覆盖。
    ///
    /// 2026-11-08 调大：原来是 2 分钟，而合盖休眠、切换 Wi-Fi、锁屏系统休眠都会造成
    /// 十几分钟到半小时的断连，重连后每条都发一次，一天能刷出 50 条「刚才和飞书断开了」，
    /// 直接把飞书对话淹没。只有「长时间断开、确实可能漏掉重要消息」才值得打扰。
    static let offlineNoticeThreshold: TimeInterval = 1800

    /// 两条断线提示之间的最小间隔（2 小时）。纯函数之外的状态见 lastOfflineNoticeAt。
    static let offlineNoticeCooldown: TimeInterval = 7200

    nonisolated static func shouldNotifyOffline(gap: TimeInterval) -> Bool {
        gap >= offlineNoticeThreshold
    }

    /// 是否该在这个时间点推送断线提示（纯函数，便于单测）：
    /// 非工作日 / 夜间静默 / 不在工作时段，一律不打扰——断线本身不影响事后取回消息。
    nonisolated static func allowedAt(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        if QuietHours.isQuiet(now: now, enabled: QuietHours.isEnabled,
                               start: QuietHours.startText, end: QuietHours.endText,
                               calendar: calendar) { return false }
        if !MorningBrief.isWorkday(now: now, calendar: calendar), MorningBrief.weekdaysOnly { return false }
        return MorningBrief.inWorkingHours(now: now, calendar: calendar)
    }

    /// 断线提示文案（纯函数，单测覆盖）：说明可能漏消息，请重发
    nonisolated static func offlineNoticeText(gap: TimeInterval) -> String {
        let minutes = max(1, Int(gap / 60))
        return "刚才和飞书断开了 \(minutes) 分钟（可能合盖休眠或网络切换），这期间你发的消息可能没收到；重要的事请重发一次。"
    }

    private func sendOfflineNotice(gap: TimeInterval) {
        // 冷却期：短时间内反复断连只提示一次，别刷屏
        guard Date().timeIntervalSince(lastOfflineNoticeAt) > Self.offlineNoticeCooldown else { return }
        // 夜间静默 / 非工作日 / 非工作时段不打扰
        guard Self.allowedAt() else {
            Self.log("offline notice skipped (quiet/off-hours) gap=\(Int(gap))s")
            return
        }
        lastOfflineNoticeAt = Date()
        guard Self.loadConfig().enabled, let chatId = Self.firstMappedChatId() else { return }
        Self.log("offline notice gap=\(Int(gap))s chat=\(chatId)")
        let text = Self.offlineNoticeText(gap: gap)
        Task { @MainActor in _ = await self.sendText(text, chatId: chatId) }
    }

    // MARK: 帧处理

    private func handleFrameData(_ data: Data) {
        guard let f = FSFrame.decode(data) else {
            if echoMode { print("SMOKE_FEISHU frame 解码失败 bytes=\(data.count)") }
            return
        }
        let typeH = f.headers.first(where: { $0.0 == "type" })?.1 ?? ""
        if f.method == 1 { Self.log("frame DATA type=\(typeH) headers=\(f.headers.count)") }
        if echoMode {
            let hsDump = f.headers.map { "\($0.0)=\($0.1)" }.joined(separator: ",")
            print("SMOKE_FEISHU frame method=\(f.method) service=\(f.service) seq=\(f.seqID) type=\(typeH) headers[\(hsDump)] payload=\(String(data: f.payload.prefix(160), encoding: .utf8) ?? "\(f.payload.count)B")")
        }
        if f.method == 0 {
            // CONTROL：pong，payload 可能带 ClientConfig 更新
            let type = f.headers.first(where: { $0.0 == "type" })?.1 ?? ""
            if type == "pong", !f.payload.isEmpty,
               let obj = try? JSONSerialization.jsonObject(with: f.payload) as? [String: Any] {
                applyClientConfig(obj)
            }
            return
        }
        // DATA
        // 注意：不能用 Dictionary(uniqueKeysWithValues:)——飞书帧头存在重复 key，
        // 标准库遇重复 key 直接 trap 崩溃（历史 bug）。重复项保留首次出现的值。
        var hs: [String: String] = [:]
        for (k, v) in f.headers where hs[k] == nil { hs[k] = v }
        guard let msgId = hs["message_id"] else {
            if echoMode { print("SMOKE_FEISHU frame 缺 message_id，headers=\(hs)") }
            return
        }
        guard let type = hs["type"] else {
            if echoMode { print("SMOKE_FEISHU frame 缺 type，msgId=\(msgId) headers=\(hs)") }
            return
        }
        let sum = Int(hs["sum"] ?? "1") ?? 1
        let seq = Int(hs["seq"] ?? "0") ?? 0
        var payload = f.payload
        if sum > 1 {
            guard let merged = mergePart(msgId: msgId, sum: sum, seq: seq, data: f.payload) else { return }
            payload = merged
        }

        // 处理业务
        switch type {
        case "event": handleEvent(payload)
        case "card": handleCard(payload)
        default: break
        }

        // 回帧：headers 原样 + biz_rt，payload = {"code":200}
        var reply = FSFrame()
        reply.seqID = f.seqID
        reply.logID = f.logID
        reply.service = f.service
        reply.method = f.method
        reply.headers = f.headers + [("biz_rt", "1")]
        let respObj: [String: Any] = ["code": 200]
        reply.payload = (try? JSONSerialization.data(withJSONObject: respObj)) ?? Data("{}".utf8)
        task?.send(.data(reply.encoded())) { _ in }
    }

    private func mergePart(msgId: String, sum: Int, seq: Int, data: Data) -> Data? {
        let now = Date()
        parts = parts.filter { now.timeIntervalSince($0.value.at) < 5 }
        if var buf = parts[msgId]?.buf {
            buf[seq] = data
            guard buf.count == sum, (0..<sum).allSatisfy({ buf[$0] != nil }) else {
                parts[msgId] = (buf, now)
                return nil
            }
            parts[msgId] = nil
            return (0..<sum).compactMap { buf[$0] }.reduce(Data(), +)
        }
        var buf: [Int: Data] = [:]
        buf[seq] = data
        parts[msgId] = (buf, now)
        return nil
    }

    // MARK: 事件处理

    struct EventMessage {
        var chatId = ""
        var chatType = ""          // p2p / group
        var messageId = ""
        var messageType = ""       // text / post / ...
        var content = ""           // 原始 JSON 字符串
        var senderOpenId = ""
    }

    func handleEvent(_ payload: Data) {
        lastMessageAt = Date()
        guard let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return }
        // 两种事件格式：
        //   v2.0：payload = {"schema":"2.0","header":{"event_type":...},"event":{...}}
        //   v1.0：payload = {"uuid":...,"type":"p2p_chat_create","event":{...}}（无 header）
        let header = obj["header"] as? [String: Any]
        let eventType = (header?["event_type"] as? String) ?? (obj["type"] as? String) ?? ""
        guard let event = obj["event"] as? [String: Any], !eventType.isEmpty else {
            Self.log("recv 无法识别的事件 payload=\(String(data: payload.prefix(160), encoding: .utf8) ?? "")")
            if echoMode { print("SMOKE_FEISHU recv 无法识别的事件 payload=\(String(data: payload.prefix(200), encoding: .utf8) ?? "")") }
            return
        }
        Self.log("recv event=\(eventType) payload=\(String(data: payload.prefix(700), encoding: .utf8) ?? "")")

        if smokeMode || echoMode {
            print("SMOKE_FEISHU recv event=\(eventType)")
        }
        guard !smokeMode else { return }

        switch eventType {
        case "im.chat.access_event.bot_p2p_chat_entered_v1":
            // 用户打开与机器人的单聊：记录 chat_id（诊断用），首次进入时打招呼
            let chatId = event["chat_id"] as? String ?? ""
            let openId = (event["operator"] as? [String: Any])?["open_id"] as? String ?? ""
            Self.log("p2p entered chat=\(chatId) open=\(openId)")
            if !chatId.isEmpty, Self.loadConfig().enabled,
               DB.shared.metaGet("feishu_chat_map")?.contains(chatId) != true {
                Task { await sendText("你好，我是研发管理工作台的管家。工作上的事直接说：建任务、查邮件、巡检服务器、跑技能都行。", chatId: chatId) }
            }
        case "im.message.receive_v1":
            guard let m = event["message"] as? [String: Any] else { return }
            var em = EventMessage()
            em.chatId = m["chat_id"] as? String ?? ""
            em.chatType = m["chat_type"] as? String ?? ""
            em.messageId = m["message_id"] as? String ?? ""
            em.messageType = m["message_type"] as? String ?? ""
            em.content = m["content"] as? String ?? ""
            if let sender = event["sender"] as? [String: Any],
               let ids = sender["sender_id"] as? [String: Any] {
                em.senderOpenId = ids["open_id"] as? String ?? ""
            }
            guard !em.chatId.isEmpty, !em.messageId.isEmpty else { return }
            Task { await handleMessage(em) }
        case "card.action.trigger":
            // 卡片按钮回调（实测：type=event 的帧，header.event_type=card.action.trigger）
            // 走「多端确认」逻辑：按 pid 找到待确认动作 → 执行/忽略 → 原地更新卡片
            Task { @MainActor in await self.handleConfirmCard(payload) }
        case "p2p.chat.created":
            // 用户第一次加机器人：打招呼
            if let chatId = event["chat_id"] as? String {
                Task { await sendText("你好，我是总管事。工作上的事直接说：建任务、查邮件、巡检服务器、跑技能都可以。", chatId: chatId) }
            }
        default:
            break
        }
    }

    private func handleCard(_ payload: Data) {
        // 卡片按钮回调：真正的「多端确认」入口（点执行才落库），逻辑在 FeishuConfirm.swift
        lastMessageAt = Date()
        Task { @MainActor in await self.handleConfirmCard(payload) }
    }

    // MARK: 消息 → 总管事

    /// 提取消息文本：text 直接取；post（富文本）递归抓所有 text 字段
    static func extractText(messageType: String, content: String) -> String {
        guard let data = content.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return "" }
        if messageType == "text", let t = obj as? [String: Any], let text = t["text"] as? String {
            // 去掉 @ 占位（群聊里 @机器人 的结构化标签）
            return text.replacingOccurrences(of: "<at[^>]*>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "</at>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if messageType == "post" {
            var texts: [String] = []
            func walk(_ v: Any) {
                if let d = v as? [String: Any] {
                    if let t = d["text"] as? String, !t.isEmpty { texts.append(t) }
                    for v in d.values { walk(v) }
                } else if let arr = v as? [Any] {
                    for v in arr { walk(v) }
                }
            }
            walk(obj)
            return texts.joined(separator: " ")
        }
        return ""
    }

    private func sessionFor(chatId: String, firstText: String) -> Int64 {
        let db = DB.shared
        var map: [String: Int64] = [:]
        if let raw = db.metaGet("feishu_chat_map"), !raw.isEmpty,
           let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: NSNumber] {
            map = obj.mapValues { $0.int64Value }
        }
        // 映射到工作台会话：同一个飞书会话始终用同一条会话记录。
        // 老映射可能指向一条已被用户删掉的会话（删了但映射还在），那样消息会写进孤儿
        // session——侧栏看不到、消息也不丢，看起来就像「飞书对话没有记录」。这里做一次存在性校验。
        if let sid = map[chatId], sid != 0, storeRef?.chatSession(sid) != nil { return sid }
        guard let store = storeRef else { return 0 }
        let sid = store.createChatSession(title: "飞书会话", source: "feishu")
        map[chatId] = sid
        if let data = try? JSONSerialization.data(withJSONObject: map.mapValues { NSNumber(value: $0) }) {
            db.metaSet("feishu_chat_map", String(data: data, encoding: .utf8) ?? "")
        }
        return sid
    }

    private func handleMessage(_ em: EventMessage) async {
        let text = Self.extractText(messageType: em.messageType, content: em.content)
        Self.log("msg chat=\(em.chatId) type=\(em.messageType) len=\(text.count) text=\(text.prefix(40))")
        guard !text.isEmpty else { Self.log("msg 丢弃：文本为空（message_type=\(em.messageType)）"); return }
        guard let store = storeRef else { Self.log("msg 丢弃：storeRef 为 nil"); return }

        // 回声自检：原样回复，并把 API 结果暴露出来（诊断接收/发送两端）
        if echoMode {
            let shown = text.isEmpty ? "(非文本消息，type=\(em.messageType))" : text
            let err = await replyText("【回声自检】收到：\(shown)", to: em.messageId, chatId: em.chatId)
            print("SMOKE_FEISHU echo chat=\(em.chatId) chatType=\(em.chatType) reply=\(err ?? "ok") text=\(shown.prefix(40))")
            return
        }

        // AI 未配置时别让用户对着机器人说话没反应
        guard !AIClient.loadConfig().apiKey.isEmpty else {
            await replyText("AI 还没在工作台里配置（设置 → AI 模型），配好后我就能干活了。", to: em.messageId, chatId: em.chatId)
            return
        }

        let sessionId = sessionFor(chatId: em.chatId, firstText: text)
        guard sessionId != 0 else { Self.log("msg 丢弃：会话映射失败"); return }
        Self.log("msg 入会话 session=\(sessionId)")

        // 立刻给这条消息挂「正在输入」标记 —— 用户在飞书里能马上看到已读，不必干等
        let typingRid = await addTyping(messageId: em.messageId)
        let typingWatchdog: Task<Void, Never>? = typingRid.map { rid in
            Task {
                // 兜底：AI 万一卡住，最迟 150 秒也要把「正在输入」摘掉
                try? await Task.sleep(nanoseconds: 150_000_000_000)
                if Task.isCancelled { return }
                await self.removeTyping(messageId: em.messageId, reactionId: rid)
                Self.log("typing 超时兜底移除 msg=\(em.messageId)")
            }
        }
        // 无论从哪条路径离开（含异常），都摘掉标记，避免一直挂着「正在输入」
        defer {
            typingWatchdog?.cancel()
            if let rid = typingRid {
                Task { await self.removeTyping(messageId: em.messageId, reactionId: rid) }
            }
        }

        // 会话命名：默认名时用首条消息命名
        if let s = store.chatSessions.first(where: { $0.id == sessionId }), s.title == "飞书会话" {
            store.touchChatSession(sessionId, title: String(text.prefix(14)))
        }

        // 历史上下文（最近 12 条）
        let saved = store.loadChat(session: sessionId)
        var history: [AIChatMsg] = []
        for m in saved.suffix(12) where !m.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            history.append(AIChatMsg(role: m.role == "user" ? .user : .assistant, content: m.text))
        }

        // appendChat：只追加，不能用 saveChat（全量重写会把会话历史清空）
        store.appendChat(session: sessionId, role: "user", text: text)

        let conf = Self.loadConfig()
        var askedQuestion = ""
        var askedOptions: [String] = []
        var hooks = AgentEngine.Hooks()
        // hooks 由 AgentEngine（@MainActor）同步调用，直接改捕获变量即可
        hooks.onOptions = { q, opts in
            askedQuestion = q
            askedOptions = opts
        }

        // 与首页共用同一条管道：模型循环 + 技能沉淀 + 运行留痕 + 记忆抽取 + 会话排序都在 ChiefTurn 里。
        // 以前这里自己抄了一遍（还漏了记忆/技能/留痕），所以飞书对话看起来「跟本地不是一个 AI」。
        let turn = await ChiefTurn.run(userText: text, history: history, store: store,
                                       channel: .feishu, hooks: hooks, sessionId: sessionId)

        var reply = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)

        // 写入类动作 / 本机动作：按配置自动执行或发确认卡。
        // 本机动作（终端 / Python / 写文件）例外——永远要人点确认，即使开了「写入动作自动执行」。
        var tail: [String] = []
        if !turn.pendingConfirm.isEmpty {
            let localActions = turn.pendingConfirm.filter { StewardTools.isLocal($0.kind) }
            let dataActions = turn.pendingConfirm.filter { !StewardTools.isLocal($0.kind) }
            if conf.autoConfirm {
                for a in dataActions {
                    let r = await ChiefExecutor.performAsync(a, store: store)
                    if r.hasPrefix("❓") {
                        // 执行器拦截了有歧义的动作（如项目名没对上）：没落库，把候选抛给用户挑
                        tail.append(r)
                    } else if r.hasPrefix("❌") {
                        tail.append("⚠️ \(a.summary) 失败：\(r)")
                    } else {
                        tail.append("✅ 已执行：\(a.summary)" + (r.isEmpty ? "" : "（\(r)）"))
                    }
                }
            }
            // 需要用户确认的：自动执行关掉时的数据写操作 + 全部本机动作
            let cardActions = localActions + (conf.autoConfirm ? [] : dataActions)
            if !cardActions.isEmpty {
                // 多端确认：做成卡片发到飞书，用户点「执行」才落库（手机也能确认）
                let pendings = enqueueConfirm(actions: cardActions, chatId: em.chatId, sessionId: sessionId)
                let cardErr = await sendConfirmCard(pendings, chatId: em.chatId, replyTo: em.messageId,
                                                    threaded: em.chatType != "p2p")
                if let cardErr {
                    // 卡片发不出去（权限/网络）别让动作静默丢掉，退回文字提示
                    for a in cardActions {
                        tail.append("⏸ 待确认：\(a.summary)（确认卡发送失败：\(cardErr)；请在工作台首页的确认卡上执行）")
                    }
                } else {
                    tail.append("☝️ 待确认 \(pendings.count) 项：在卡片上点「执行」或「忽略」")
                }
            }
        }

        if !turn.sedimentedSkills.isEmpty {
            tail.append("🆕 已沉淀技能：" + turn.sedimentedSkills.map { "《\($0)》" }.joined(separator: "、")
                        + "（下次遇到同类场景我会直接按这套步骤做）")
        }
        if turn.askedUser, !askedQuestion.isEmpty {
            tail.append("❓ \(askedQuestion)" + (askedOptions.isEmpty ? "" : "\n可选：" + askedOptions.joined(separator: " / ")))
        }
        if !tail.isEmpty {
            reply = reply.isEmpty ? tail.joined(separator: "\n") : reply + "\n\n" + tail.joined(separator: "\n")
        }
        if reply.isEmpty { reply = "（这轮没有产出结论，再补充点信息试试）" }
        if turn.text.hasPrefix("❌ ") { lastError = String(turn.text.dropFirst(2)) }

        store.appendChat(session: sessionId, role: "assistant", text: reply)
        // 单聊平铺直发（像正常对话、也便于客户端展示已读）；群聊用话题回复挂到原消息下
        let threaded = (em.chatType != "p2p")
        let err = await replyMarkdown(reply, to: em.messageId, chatId: em.chatId, threaded: threaded)
        Self.log("reply session=\(sessionId) chatType=\(em.chatType) result=\(err ?? "ok") len=\(reply.count)")
    }

    /// 回复 AI markdown：普通回复走富文本（post + md 块）；带表格的回复走卡片——
    /// 飞书的 markdown 组件不支持表格语法，表格得用卡片里的原生 table 组件来画
    /// （转换逻辑见 FeishuRichCard.swift）。
    /// threaded=true 用「回复」挂到原消息下（群聊），单聊平铺直发
    @discardableResult
    func replyMarkdown(_ md: String, to messageId: String, chatId: String, threaded: Bool = true) async -> String? {
        // 有表格 → 优先走卡片（文本段 + 原生表格组件）；
        // 卡片失败 → 降级 post 富文本（表格条目化兜底）→ 再降级纯文本。
        if FeishuRichCard.containsTable(md) {
            if let cardErr = await sendCard(md, chatId: chatId, replyTo: threaded ? messageId : nil) {
                Self.log("卡片发送降级 post：\(cardErr)")
            } else {
                return nil
            }
        }
        let text = Self.feishuMarkdown(md)
        let post: [String: Any] = ["zh_cn": ["content": [[["tag": "md", "text": text]]]]]
        let content = (try? JSONSerialization.data(withJSONObject: post)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        do {
            if threaded {
                _ = try await imAPI("/messages/\(messageId)/reply",
                                    body: ["msg_type": "post", "content": content])
            } else {
                _ = try await imAPI("/messages?receive_id_type=chat_id",
                                    body: ["receive_id": chatId,
                                           "msg_type": "post",
                                           "content": content])
            }
            return nil
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if let fb = await sendText(Self.plainText(md), chatId: chatId) {
                return "富文本回复失败（\(msg)）→ 纯文本直发也失败（\(fb)）"
            }
            return "富文本回复失败（\(msg)）→ 纯文本直发成功"
        }
    }

    /// 飞书消息卡片（interactive）发送：文本段走 markdown 组件，表格段走原生 table 组件
    /// （飞书 markdown 组件不支持表格，直接塞竖线语法只会显示成裸文本）。
    /// replyTo 非空时以回复形式进入该消息的话题串。返回 nil 表示成功，否则返回错误描述（由调用方决定降级）。
    func sendCard(_ mdText: String, chatId: String, replyTo: String? = nil) async -> String? {
        let card = FeishuRichCard.card(fromMarkdown: mdText)
        guard let content = (try? JSONSerialization.data(withJSONObject: card)).flatMap({ String(data: $0, encoding: .utf8) }) else {
            return "卡片 JSON 序列化失败"
        }
        do {
            if let replyTo {
                _ = try await imAPI("/messages/\(replyTo)/reply",
                                    body: ["msg_type": "interactive", "content": content])
            } else {
                _ = try await imAPI("/messages?receive_id_type=chat_id",
                                    body: ["receive_id": chatId,
                                           "msg_type": "interactive",
                                           "content": content])
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }


    // MARK: 飞书 OpenAPI

    private func tenantAccessToken() async throws -> String {
        // 2026-11-06 修正：原写法 Date().timeIntervalSince(expiresAt) > 60 的语义是
        // 「已过期 60 秒以上才复用缓存」，判断写反了——token 一旦过期就永远复用那个死 token，
        // 于是应用跑过夜后第一次及之后所有推送都报 99991663（11-05、11-06 的日报全部丢失）。
        // 正确语义：距离过期还有 60 秒以上才复用缓存，否则重新获取。
        if let t = tenantToken, t.expiresAt.timeIntervalSinceNow > 60 { return t.token }
        let c = Self.loadConfig()
        var req = URLRequest(url: URL(string: "https://open.feishu.cn/open-apis/auth/v3/tenant_access_token/internal")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["app_id": c.appId, "app_secret": c.appSecret])
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "feishu", code: -1, userInfo: [NSLocalizedDescriptionKey: "获取 tenant_access_token 响应解析失败"])
        }
        guard let code = obj["code"] as? Int, code == 0,
              let token = obj["tenant_access_token"] as? String else {
            let msg = obj["msg"] as? String ?? "获取 tenant_access_token 失败"
            throw NSError(domain: "feishu", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        let expire = obj["expire"] as? Int ?? 7200
        tenantToken = (token, Date().addingTimeInterval(TimeInterval(expire)))
        return token
    }

    func imAPI(_ path: String, body: [String: Any], method: String = "POST") async throws -> [String: Any] {
        do {
            return try await imAPIOnce(path, body: body, method: method)
        } catch let error as NSError where error.domain == "feishu" && error.code == 99991663 {
            // token 被服务端提前作废（应用重新发布、凭证变更、或其它实例刷新过）：
            // 清掉本地缓存再试一次，避免一次失效把整条推送链路永久卡死。
            tenantToken = nil
            return try await imAPIOnce(path, body: body, method: method)
        }
    }

    private func imAPIOnce(_ path: String, body: [String: Any], method: String = "POST") async throws -> [String: Any] {
        let token = try await tenantAccessToken()
        // path 里带 message_id 等外部 id：拼不出合法 URL 时抛错，不用强解包把整个进程带走
        guard let url = URL(string: "https://open.feishu.cn/open-apis/im/v1\(path)") else {
            throw NSError(domain: "feishu", code: -1, userInfo: [NSLocalizedDescriptionKey: "接口地址拼接失败：\(path)"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if method == "GET" || method == "DELETE" {
            // DELETE 不带 body（飞书 reaction 删除接口按路径参数定位）
        } else {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "feishu", code: -1, userInfo: [NSLocalizedDescriptionKey: "发送消息响应解析失败"])
        }
        if let code = obj["code"] as? Int, code != 0 {
            let msg = obj["msg"] as? String ?? "unknown"
            if code == 99991672 || msg.contains("permission") {
                throw NSError(domain: "feishu", code: code, userInfo: [NSLocalizedDescriptionKey: "发消息被拒（\(code)）：需要在飞书开放平台开通「获取与发送单聊、群组消息」权限"])
            }
            throw NSError(domain: "feishu", code: code, userInfo: [NSLocalizedDescriptionKey: "发消息失败（\(code)）：\(msg)"])
        }
        return obj
    }

    // MARK: - 「正在输入」= 已读（飞书没有标记已读的 API）
    //
    // 飞书开放平台只提供「查询谁读了机器人消息」(read_users) 和「用户读了机器人消息」事件，
    // 没有任何接口能让机器人把用户发来的消息标为已读。
    // 实际做法（hermes/OpenClaw 同款）：给用户那条消息加一个内置 emoji reaction "Typing"，
    // 飞书客户端收到后即把该消息呈现为「正在输入」，发送者一侧随之显示「已读」。
    //   POST   /im/v1/messages/{message_id}/reactions  {"reaction_type":{"emoji_type":"Typing"}}
    //   DELETE /im/v1/messages/{message_id}/reactions/{reaction_id}
    // reaction 会一直存在，所以回复结束必须删掉；另外加超时兜底，避免 AI 卡住时一直「正在输入」。

    /// 给消息加「正在输入」标记，返回 reaction_id（失败返回 nil，不影响主流程）
    @discardableResult
    func addTyping(messageId: String) async -> String? {
        do {
            let obj = try await imAPI("/messages/\(messageId)/reactions",
                                      body: ["reaction_type": ["emoji_type": "Typing"]])
            let rid = (obj["data"] as? [String: Any])?["reaction_id"] as? String
            Self.log("typing add msg=\(messageId) reaction=\(rid ?? "-")")
            return rid
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            // 常见原因：缺 im:message.reactions:write_only 权限、或应用版本未发布
            Self.log("typing add 失败 msg=\(messageId) err=\(msg)")
            return nil
        }
    }

    /// 摘掉「正在输入」标记
    func removeTyping(messageId: String, reactionId: String) async {
        do {
            _ = try await imAPI("/messages/\(messageId)/reactions/\(reactionId)", body: [:], method: "DELETE")
            Self.log("typing remove msg=\(messageId) reaction=\(reactionId)")
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            // 已被超时任务删掉时会报「不存在」，属正常，不必吵
            Self.log("typing remove 失败 msg=\(messageId) err=\(msg)")
        }
    }

    /// 回复某条消息（保持上下文）。返回 nil 表示成功，否则是错误描述
    @discardableResult
    func replyText(_ text: String, to messageId: String, chatId: String) async -> String? {
        do {
            let content = ["text": text]
            _ = try await imAPI("/messages/\(messageId)/reply",
                                body: ["msg_type": "text",
                                       "content": String(data: try JSONSerialization.data(withJSONObject: content), encoding: .utf8) ?? "{}"])
            return nil
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            // reply 失败退化为按 chat_id 直发
            if let fallback = await sendText(text, chatId: chatId) {
                return "reply失败（\(msg)）→ 直发也失败（\(fallback)）"
            }
            return "reply失败（\(msg)）→ 直发成功"
        }
    }

    /// 按 chat_id 直发。返回 nil 表示成功，否则是错误描述
    @discardableResult
    func sendText(_ text: String, chatId: String) async -> String? {
        do {
            let content = ["text": text]
            _ = try await imAPI("/messages?receive_id_type=chat_id",
                                body: ["receive_id": chatId,
                                       "msg_type": "text",
                                       "content": String(data: try JSONSerialization.data(withJSONObject: content), encoding: .utf8) ?? "{}"])
            return nil
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            lastError = msg
            return msg
        }
    }

    // MARK: 连通性自检（设置页「测试连接」）：token + endpoint 各走一次

    func testConnection() async -> String {
        let c = Self.loadConfig()
        guard !c.appId.isEmpty, !c.appSecret.isEmpty else { return "❌ 请先填写 App ID 与 App Secret" }
        do {
            _ = try await tenantAccessToken()
            let ep = try await fetchEndpoint(appId: c.appId, appSecret: c.appSecret)
            guard ep.code == 0 else { return "❌ 获取连接端点失败：\(ep.msg)" }
            let host = URL(string: ep.url)?.host ?? "?"
            return "✅ 凭证有效，长连接网关可达（\(host)）。机器人已就绪，把应用发布后即可在飞书里对话。"
        } catch {
            return "❌ \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }
}
