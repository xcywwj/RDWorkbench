import Foundation

// 远程会话：登录态、当前用户、工作空间与统计。
// token 用 SecretVault 加密后存本地 meta（与仓库 token 同一套处理）。
// 数据源：只支持在线服务端（服务端快照 + 在线写），不再提供本地 SQLite 模式。

@MainActor
final class RemoteSession: ObservableObject {
    @Published var baseURL: String {
        didSet {
            UserDefaults.standard.set(baseURL, forKey: Self.baseURLKey)
            UserDefaults.standard.set(baseURL, forKey: Self.urlMigratedKey)
        }
    }
    @Published private(set) var user: RemoteUser?
    @Published private(set) var orgs: [RemoteOrg] = []
    @Published private(set) var stats: RemoteStats?
    @Published private(set) var busy = false
    @Published private(set) var lastError: String?
    @Published private(set) var connectedAt: Date?
    @Published private(set) var lastWorkRefresh: Date?

    let device = DeviceExecutor()

    private var token: String?
    private var api: RemoteAPI?
    private var pullingSettings = false
    private var pendingSettingKeys: Set<String> = []
    private var settingPushTask: Task<Void, Never>?
    private var snapshotRequest = 0
    private var appliedSnapshotRequest = 0

    private static let baseURLKey = "remote.baseURL"
    private static let urlMigratedKey = "remote.baseURL.v2"
    private static let tokenMetaKey = "remote.token"
    private static let credMetaKey = "remote.cred"
    static let defaultBaseURL = "http://127.0.0.1:18080"

    init() {
        let stored = UserDefaults.standard.string(forKey: Self.baseURLKey)
        let saved = stored ?? Self.defaultBaseURL
        baseURL = saved
        // 只支持在线数据源：不再读取历史「本地/在线」开关，也不回退到本地 SQLite。
        RemoteBridge.shared.mode = "online"

        let sealed = DB.shared.metaGet(Self.tokenMetaKey) ?? ""
        if !sealed.isEmpty {
            token = SecretVault.open(sealed)
        }
        api = RemoteAPI(baseURL: saved, token: token)
        if stored != saved {
            UserDefaults.standard.set(saved, forKey: Self.baseURLKey)
            UserDefaults.standard.set(saved, forKey: Self.urlMigratedKey)
        }
        NotificationCenter.default.addObserver(forName: .wbSettingChanged, object: nil, queue: .main) { [weak self] note in
            guard let key = note.userInfo?["key"] as? String else { return }
            self?.queueSettingPush(key)
        }
        if isLocalServer {
            Task {
                // 本地版：服务是 app 刚拉起的，可能还没就绪（Java 启动 3~5s），最多重试 20s。
                // 免登录：每次启动都走 local-login，不依赖上次的 token（服务内存会话重启即失效）。
                for _ in 0..<20 {
                    if await localAutoLogin() { break }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        } else if token != nil {
            Task { await refresh() }
        }
    }

    var isLoggedIn: Bool { user != nil }

    /// 本地单机版的默认地址是本机 127.0.0.1:18080；这种地址下自动免登录。
    var isLocalServer: Bool {
        baseURL.contains("127.0.0.1") || baseURL.contains("localhost")
    }

    var statusText: String {
        if let user {
            let name = user.nickname?.isEmpty == false ? user.nickname! : user.username
            return "已连接 · \(name)"
        }
        return "未连接"
    }

    var orgName: String {
        orgs.first(where: { $0.current == true })?.name ?? orgs.first?.name ?? "—"
    }

    /// 数据源固定为在线服务端；保留这个属性是为了让各页面不必再关心模式分支。
    var onlineMode: Bool { true }

    /// 本地单机版：拉起本机服务后无需登录页，直接以本机管理员进入。
    @discardableResult
    func localAutoLogin() async -> Bool {
        do {
            let result = try await RemoteAPI(baseURL: baseURL, token: nil).localLogin()
            token = result.token
            DB.shared.metaSet(Self.tokenMetaKey, SecretVault.seal(result.token))
            DB.shared.metaSet(Self.credMetaKey, "")
            api = RemoteAPI(baseURL: baseURL, token: result.token)
            user = result.user
            lastError = nil
            await loadOrgAndStats()
            await refreshWork()
            await pullSettings()
            device.start(baseURL: baseURL, token: result.token)
            installWriter()
            connectedAt = Date()
            return true
        } catch {
            lastError = "本机服务还没就绪：\(error.localizedDescription)"
            return false
        }
    }

    func login(username: String, password: String) async {
        busy = true
        lastError = nil
        defer { busy = false }
        do {
            let client = RemoteAPI(baseURL: baseURL, token: nil)
            let result = try await client.login(username: username, password: password)
            token = result.token
            DB.shared.metaSet(Self.tokenMetaKey, SecretVault.seal(result.token))
            DB.shared.metaSet(Self.credMetaKey, SecretVault.seal("\(username)\u{1f}\(password)"))
            api = RemoteAPI(baseURL: baseURL, token: result.token)
            user = result.user
            await loadOrgAndStats()
            await refreshWork()
            await pullSettings()
            device.start(baseURL: baseURL, token: result.token)
            installWriter()
            connectedAt = Date()
        } catch {
            lastError = error.localizedDescription
            user = nil
            token = nil
        }
    }

    func logout() async {
        device.stop()
        RemoteBridge.shared.writer = nil
        if let api {
            try? await api.logout()
        }
        token = nil
        DB.shared.metaSet(Self.tokenMetaKey, "")
        user = nil
        orgs = []
        stats = nil
        connectedAt = nil
        lastWorkRefresh = nil
        RemoteBridge.shared.clear()
        NotificationCenter.default.post(name: .wbRemoteChanged, object: nil)
        api = RemoteAPI(baseURL: baseURL, token: nil)
    }

    func refresh() async {
        guard token != nil, let api else { return }
        busy = true
        lastError = nil
        defer { busy = false }
        do {
            user = try await api.me()
            await loadOrgAndStats()
            await refreshWork()
            if let token { device.start(baseURL: baseURL, token: token) }
            installWriter()
            connectedAt = Date()
        } catch {
            lastError = error.localizedDescription
            if case RemoteError.business(let code, _) = error, code == 40100 {
                // 登录一次长期在线：token 失效时用保存的凭据静默重登，失败才退回未登录
                if await silentRelogin() { return }
                token = nil
                DB.shared.metaSet(Self.tokenMetaKey, "")
                user = nil
            }
        }
    }

    /// 用保存的账号密码静默重登（token 失效时用）。成功返回 true。
    private func silentRelogin() async -> Bool {
        if isLocalServer { return await localAutoLogin() }
        guard let sealed = DB.shared.metaGet(Self.credMetaKey), !sealed.isEmpty else { return false }
        let plain = SecretVault.open(sealed)
        guard let sep = plain.range(of: "\u{1f}") else { return false }
        let username = String(plain[..<sep.lowerBound])
        let password = String(plain[sep.upperBound...])
        guard !username.isEmpty, !password.isEmpty else { return false }
        do {
            let client = RemoteAPI(baseURL: baseURL, token: nil)
            let result = try await client.login(username: username, password: password)
            token = result.token
            DB.shared.metaSet(Self.tokenMetaKey, SecretVault.seal(result.token))
            api = RemoteAPI(baseURL: baseURL, token: result.token)
            user = result.user
            await loadOrgAndStats()
            await refreshWork()
            device.start(baseURL: baseURL, token: result.token)
            installWriter()
            connectedAt = Date()
            lastError = nil
            return true
        } catch {
            return false
        }
    }

    func testConnection() async {
        busy = true
        lastError = nil
        defer { busy = false }
        do {
            let ok = try await RemoteAPI(baseURL: baseURL, token: nil).health()
            if ok {
                connectedAt = Date()
            } else {
                lastError = "健康检查未通过（/actuator/health 不是 UP）"
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Agent

    func agentStream(message: String, sessionId: Int64?, model: String?,
                     useKnowledge: Bool? = nil, kbProjectId: Int64? = nil,
                     contextType: String? = nil, contextId: Int64? = nil) -> AsyncThrowingStream<RemoteAgentEvent, Error> {
        guard let api else {
            return AsyncThrowingStream { $0.finish(throwing: RemoteError.business(40100, "请先登录服务端")) }
        }
        return api.agentStream(message: message, sessionId: sessionId, model: model,
                               useKnowledge: useKnowledge, kbProjectId: kbProjectId,
                               contextType: contextType, contextId: contextId)
    }

    func decideSuggestion(id: Int64, accept: Bool) async throws {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        try await api.decideSuggestion(id: id, accept: accept)
    }

    func decideProposal(notificationId: Int64, accept: Bool) async throws {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        struct Body: Encodable { let accept: Bool }
        let body = try JSONEncoder().encode(Body(accept: accept))
        try await api.requestNoContent("/api/v1/notifications/\(notificationId)/proposal-decide",
                                       method: "POST", body: body)
    }

    /// AI 提议统一收件箱：proactive_proposal + agent_suggestions 混排
    func aiInbox() async throws -> [RemoteInboxItem] {
        guard token != nil, let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.request("/api/v1/inbox")
    }

    /// 收件箱里的采纳/忽略：提案走 workbench 的同一套执行逻辑，建议走 suggestion 的决策接口
    func decideInboxItem(_ item: RemoteInboxItem, accept: Bool) async throws {
        guard token != nil, let api else { throw RemoteError.business(40100, "请先登录服务端") }
        struct Body: Encodable { let accept: Bool }
        let body = try JSONEncoder().encode(Body(accept: accept))
        let path = item.source == "proposal"
            ? "/api/v1/inbox/proposal/\(item.sourceId)/decide"
            : "/api/v1/inbox/suggestion/\(item.sourceId)/decide"
        try await api.requestNoContent(path, method: "POST", body: body)
    }

    func sendMail(accountId: Int64, to: String, subject: String, body: String) async throws {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        try await api.sendMail(accountId: accountId, to: to, cc: "", subject: subject, body: body, htmlBody: nil)
    }

    func syncMailAccount(_ id: Int64) async throws -> Int {
        guard token != nil, let api else {
            throw RemoteError.business(40100, "请先登录服务端")
        }
        return try await api.syncMailAccount(id)
    }

    func workNotifications() async throws -> [WorkNotification] {
        guard token != nil, let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.request("/api/v1/notifications")
    }

    func runCloudBriefing(_ mode: BriefingMode) async throws {
        guard token != nil, let api else { throw RemoteError.business(40100, "请先登录服务端") }
        let _: Int64 = try await api.request("/api/v1/agent/briefings/\(mode.rawValue)/run",
                                             method: "POST", timeout: 130)
    }

    func openWorkNotification(_ id: Int64) async throws -> WorkNotificationDetail {
        guard token != nil, let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.request("/api/v1/notifications/\(id)/open", method: "POST")
    }

    @discardableResult
    func refreshMail() async -> String? {
        await refreshData()
    }

    /// 用户主动刷新时保留旧数据，同时把本次失败反馈给发起操作的界面。
    func refreshData() async -> String? {
        do {
            try await fetchWork()
            return nil
        } catch {
            if case RemoteError.business(40100, _) = error, await silentRelogin() {
                do {
                    try await fetchWork()
                    return nil
                } catch {
                    return Self.remoteErrorText(error)
                }
            }
            return Self.remoteErrorText(error)
        }
    }

    func aiConfig() async -> RemoteAiConfig? {
        guard let api else { return nil }
        return try? await api.aiConfig()
    }

    func feishuConfig() async throws -> RemoteFeishuConfig {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.feishuConfig()
    }

    func saveFeishuConfig(appId: String, appSecret: String, chatMap: String, enabled: Int) async throws -> RemoteFeishuConfig {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.saveFeishuConfig(appId: appId, appSecret: appSecret, chatMap: chatMap, enabled: enabled)
    }

    func saveAIConfig(baseUrl: String, model: String, apiKey: String) async throws -> RemoteAiConfig {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.saveAIConfig(baseUrl: baseUrl, model: model, apiKey: apiKey, enabled: 1)
    }

    func kbEmbeddingConfig() async -> RemoteKbEmbeddingConfig? {
        guard let api else { return nil }
        return try? await api.kbEmbeddingConfig()
    }

    func saveKbEmbeddingConfig(enabled: Bool, baseUrl: String, model: String,
                               dimensions: Int, apiKey: String) async throws -> RemoteKbEmbeddingConfig {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.saveKbEmbeddingConfig(enabled: enabled, baseUrl: baseUrl, model: model,
                                                  dimensions: dimensions, apiKey: apiKey)
    }

    func testKbEmbedding() async throws -> Int {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.testKbEmbedding()
    }

    func reindexKbAll() async throws -> Int {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.reindexKbAll()
    }

    func kbDocuments(projectId: Int64? = nil) async throws -> [RemoteKbDocument] {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.kbDocuments(projectId: projectId)
    }

    func kbDocument(id: Int64) async throws -> RemoteKbDocument {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.kbDocument(id: id)
    }

    func uploadKbDocument(projectId: Int64?, fileURL: URL) async throws {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        try await api.uploadKbDocument(projectId: projectId, fileURL: fileURL)
    }

    func setKbDocumentProject(id: Int64, projectId: Int64?) async throws {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        try await api.setKbDocumentProject(id: id, projectId: projectId)
    }

    func skills() async throws -> [RemoteSkill] {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.skills()
    }

    func chatSessions() async -> [RemoteChatSession] {
        guard let api else { return [] }
        return (try? await api.chatSessions()) ?? []
    }

    func deleteChatSession(_ id: Int64) async {
        guard let api else { return }
        try? await api.deleteChatSession(sessionId: id)
    }

    func renameChatSession(_ id: Int64, _ title: String) async {
        guard let api else { return }
        try? await api.renameChatSession(sessionId: id, title: title)
    }

    func chatMessages(sessionId: Int64) async -> [RemoteChatMessage] {
        guard let api else { return [] }
        return (try? await api.chatMessages(sessionId: sessionId)) ?? []
    }

    func decide(id: Int64, approve: Bool) async throws -> RemoteConfirmation {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.decideConfirmation(id: id, approve: approve)
    }

    // MARK: - 设置同步（服务端 sys_setting）

    /// 把服务端设置写回本地 meta：设置页仍读 meta，但值的真源在服务端。
    func pullSettings() async {
        guard let api, let items = try? await api.settings() else { return }
        pullingSettings = true
        defer { pullingSettings = false }
        for (key, value) in items where !key.hasPrefix("enc:") {
            DB.shared.metaSet(key, value)
        }
    }

    /// 单条设置变更：收集 key，debounce 800ms 后只推这些 key（避免整包覆盖）。
    private func queueSettingPush(_ key: String) {
        guard !pullingSettings, !key.hasPrefix("pw_") else { return }
        guard !SecretVault.metaKeys.contains(key) else { return }
        pendingSettingKeys.insert(key)
        settingPushTask?.cancel()
        settingPushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            await self?.flushSettingPush()
        }
    }

    private func flushSettingPush() async {
        guard let api, !pendingSettingKeys.isEmpty else { return }
        var items: [String: String] = [:]
        for key in pendingSettingKeys {
            if let value = DB.shared.metaGet(key), !value.hasPrefix("enc:") {
                items[key] = value
            }
        }
        pendingSettingKeys.removeAll()
        if !items.isEmpty {
            try? await api.pushSettings(items)
        }
    }

    /// 把本地 meta 推到服务端（敏感值过滤）。
    func pushSettings() async {
        guard let api else { return }
        let rows = DB.shared.query("SELECT key, value FROM meta")
        var items: [String: String] = [:]
        for row in rows {
            guard let key = row["key"], let value = row["value"] else { continue }
            if key.hasPrefix("pw_") || value.hasPrefix("enc:") { continue }
            items[key] = value
        }
        try? await api.pushSettings(items)
    }

    // MARK: - 在线写

    private func installWriter() {
        RemoteBridge.shared.writer = { [weak self] op in
            Task { await self?.perform(op) }
        }
        RemoteBridge.shared.refresh = { [weak self] in
            await self?.refreshWork()
        }
        RemoteBridge.shared.saveProjectAwait = { [weak self] p in
            guard let self else { return "会话已关闭，请重试" }
            return await self.persistProject(p)
        }
        RemoteBridge.shared.saveTaskAwait = { [weak self] task, version in
            guard let self else { return "会话已关闭，请重试" }
            return await self.persistTask(task, version: version)
        }
    }

    private func sendProjectWrite(_ p: Project, with client: RemoteAPI) async throws {
        if p.id == 0 {
            try await client.createProject(p)
        } else {
            try await client.updateProject(p, version: projectVersion(p.id))
        }
    }

    /// 等待服务端确认的项目保存：成功返回 nil，失败返回可读原因（供新建/编辑弹窗保留表单并提示）。
    func persistProject(_ p: Project) async -> String? {
        guard let api else { return "尚未连接服务端，请到「设置 → 服务端连接」登录后重试" }
        do {
            try await sendProjectWrite(p, with: api)
        } catch {
            // 服务端重启/Redis 重启后旧 token 会失效：用本机保存的凭据静默重登后重试一次
            if case RemoteError.business(40100, _) = error, await silentRelogin(), let renewed = self.api {
                do {
                    try await sendProjectWrite(p, with: renewed)
                } catch {
                    let msg = Self.remoteErrorText(error)
                    lastError = "写操作失败：\(msg)"
                    return msg
                }
            } else {
                let msg = Self.remoteErrorText(error)
                lastError = "写操作失败：\(msg)"
                return msg
            }
        }
        lastError = nil
        await refreshWork()
        return nil
    }

    private func sendTaskWrite(_ task: TaskItem, version: Int64?, with client: RemoteAPI) async throws -> RemoteTask {
        if task.id == 0 { return try await client.createTask(task) }
        guard let version else {
            throw RemoteError.business(40900, "无法确认任务版本，请刷新数据后重新打开任务")
        }
        return try await client.updateTask(task, version: version)
    }

    func persistTask(_ task: TaskItem, version: Int64?) async -> String? {
        guard token != nil, let api else {
            return "尚未连接服务端，请到「设置 → 服务端连接」登录后重试"
        }
        do {
            let saved: RemoteTask
            let savingClient: RemoteAPI
            do {
                saved = try await sendTaskWrite(task, version: version, with: api)
                savingClient = api
            } catch RemoteError.business(40100, _) {
                guard await silentRelogin(), let renewed = self.api else {
                    return Self.remoteErrorText(RemoteError.business(40100, "登录已过期"))
                }
                saved = try await sendTaskWrite(task, version: version, with: renewed)
                savingClient = renewed
            }
            if self.api === savingClient, var snapshot = RemoteBridge.shared.snapshot {
                // 以服务端返回的 ID 和版本更新列表，阻止写入前发起的刷新覆盖已确认的数据。
                snapshotRequest += 1
                appliedSnapshotRequest = snapshotRequest
                if let index = snapshot.tasks.firstIndex(where: { $0.id == saved.id }) {
                    snapshot.tasks[index] = saved
                } else {
                    snapshot.tasks.insert(saved, at: 0)
                }
                RemoteBridge.shared.snapshot = snapshot
                NotificationCenter.default.post(name: .wbRemoteChanged, object: nil)
            }
            if self.api === savingClient {
                Task { await refreshWork() }
            }
            return nil
        } catch {
            if case RemoteError.business(40900, _) = error {
                return "任务版本已变化或无法确认。请保留当前草稿，刷新后重新打开任务核对。"
            }
            return Self.remoteErrorText(error)
        }
    }

    static func remoteErrorText(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .timedOut:
                return "等待服务端响应超时，请刷新确认当前结果后再重试"
            case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed:
                return "无法连接服务端，请检查网络或服务端状态后重试"
            default:
                break
            }
        }
        if case RemoteError.business(40100, _) = error {
            return "登录已过期，请到「设置 → 服务端连接」刷新或重新登录"
        }
        return error.localizedDescription
    }

    private func taskVersion(_ id: Int64) -> Int64 {
        RemoteBridge.shared.snapshot?.tasks.first(where: { $0.id == id })?.version ?? 0
    }

    private func projectVersion(_ id: Int64) -> Int64 {
        RemoteBridge.shared.snapshot?.projects.first(where: { $0.id == id })?.version ?? 0
    }

    private func perform(_ op: RemoteWriteOp) async {
        guard let api else { return }
        do {
            switch op {
            case .saveProject(let p):
                if p.id == 0 {
                    try await api.createProject(p)
                } else {
                    try await api.updateProject(p, version: projectVersion(p.id))
                }
            case .deleteProject(let id):
                try await api.deleteProject(id)
            case .saveTask(let t):
                _ = try await sendTaskWrite(t, version: taskVersion(t.id), with: api)
            case .deleteTask(let id):
                try await api.deleteTask(id)
            case .setTaskStatus(let id, let status):
                let sort = RemoteBridge.shared.snapshot?.tasks.first(where: { $0.id == id })?.sort ?? 0
                try await api.patchTaskStatus(id: id, status: status, sort: sort, version: taskVersion(id))
            case .saveReport(let r):
                if r.id == 0 { try await api.createReport(r) } else { try await api.updateReport(r) }
            case .deleteReport(let id):
                try await api.deleteReport(id)
            case .saveMeeting(let m):
                if m.id == 0 { try await api.createMeeting(m) } else { try await api.updateMeeting(m) }
            case .deleteMeeting(let id):
                try await api.deleteMeeting(id)
            case .saveEvent(let e):
                if e.id == 0 { try await api.createEvent(e) } else { try await api.updateEvent(e) }
            case .deleteEvent(let id):
                try await api.deleteEvent(id)
            case .saveTalk(let t):
                if t.id == 0 { try await api.createTalk(t) } else { try await api.updateTalk(t) }
            case .deleteTalk(let id):
                try await api.deleteTalk(id)
            case .saveMailAccount(let a):
                if a.id == 0 { try await api.createMailAccount(a) } else { try await api.updateMailAccount(a) }
            case .deleteMailAccount(let id):
                try await api.deleteMailAccount(id)
            case .saveMailDraft(let d):
                try await api.saveMailDraft(d)
            case .deleteMailDraft(let id):
                try await api.deleteMailDraft(id)
            case .saveMailOutbox(let o):
                try await api.saveMailOutbox(o)
            case .setMailOutboxStatus(let id, let status):
                try await api.setMailOutboxStatus(id, status: status)
            case .setMailRead(let id, let read):
                if read { try await api.markMailRead(id) }
            case .saveSkill(let s):
                try await api.saveSkill(s)
            case .deleteSkill(let id):
                try await api.deleteSkill(id)
            }
            await refreshWork()
        } catch {
            lastError = "写操作失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 代码工作区

    func codeRepos() async throws -> [RemoteCodeRepo] {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.codeRepos()
    }

    func createCodeRepo(name: String, projectId: Int64?, repoUrl: String, defaultBranch: String,
                        deviceId: String, localPath: String, buildCmd: String) async throws -> RemoteCodeRepo {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.createCodeRepo(name: name, projectId: projectId, repoUrl: repoUrl,
                                            defaultBranch: defaultBranch, deviceId: deviceId,
                                            localPath: localPath, buildCmd: buildCmd)
    }

    func updateCodeRepo(id: Int64, name: String, projectId: Int64?, repoUrl: String,
                        defaultBranch: String, deviceId: String, localPath: String,
                        buildCmd: String, version: Int64) async throws -> RemoteCodeRepo {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.updateCodeRepo(id: id, name: name, projectId: projectId, repoUrl: repoUrl,
                                            defaultBranch: defaultBranch, deviceId: deviceId,
                                            localPath: localPath, buildCmd: buildCmd, version: version)
    }

    func deleteCodeRepo(id: Int64) async throws {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        try await api.deleteCodeRepo(id: id)
    }

    func setCodeRepoDir(id: Int64, deviceId: String, localPath: String) async throws -> RemoteCodeRepo {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.setCodeRepoDir(id: id, deviceId: deviceId, localPath: localPath)
    }

    func syncCodeRepo(id: Int64) async throws -> RemoteCodeDispatch {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.syncCodeRepo(id: id)
    }

    func buildCodeRepo(id: Int64) async throws -> RemoteCodeDispatch {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.buildCodeRepo(id: id)
    }

    func openCodeIDE(id: Int64) async throws -> RemoteCodeDispatch {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.openCodeIDE(id: id)
    }

    func codeJob(id: Int64) async throws -> RemoteCodeJob {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.codeJob(id: id)
    }

    func devices() async throws -> [RemoteDeviceInfo] {
        guard let api else { throw RemoteError.business(40100, "请先登录服务端") }
        return try await api.devices()
    }

    // MARK: - 内部

    private func loadOrgAndStats() async {
        guard let api else { return }
        orgs = (try? await api.orgs()) ?? []
        stats = try? await api.kbStats()
    }

    /// 拉业务快照 → 写 RemoteBridge → 通知 Store 重载。
    private func refreshWork() async {
        do {
            try await fetchWork()
        } catch {
            lastError = "刷新数据失败：\(Self.remoteErrorText(error))"
        }
    }

    private func fetchWork() async throws {
        guard token != nil, let api else {
            throw RemoteError.business(40100, "请先登录服务端")
        }
        snapshotRequest += 1
        let request = snapshotRequest
        let snapshot = try await api.snapshot()
        guard self.api === api else { throw CancellationError() }
        guard request > appliedSnapshotRequest else { return }
        appliedSnapshotRequest = request
        RemoteBridge.shared.snapshot = snapshot
        lastWorkRefresh = snapshot.fetchedAt
        NotificationCenter.default.post(name: .wbRemoteChanged, object: nil)
    }
}
