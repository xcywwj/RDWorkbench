import Foundation

// 业务数据拉取 + Agent 流式对话。与 RemoteAPI 同属一层，拆文件只为按用途分。

extension RemoteAPI {

    func projects(size: Int = 200) async throws -> RemotePage<RemoteProject> {
        try await request("/api/v1/work/projects?page=1&size=\(size)")
    }

    func tasks() async throws -> [RemoteTask] {
        var items: [RemoteTask] = []
        var page = 1
        while true {
            let result: RemotePage<RemoteTask> = try await request("/api/v1/work/tasks?page=\(page)&size=100")
            items.append(contentsOf: result.items)
            if result.items.isEmpty || items.count >= result.total { return items }
            page += 1
        }
    }

    func members(size: Int = 200) async throws -> RemotePage<RemoteMember> {
        try await request("/api/v1/work/members?page=1&size=\(size)")
    }

    func reports(size: Int = 100) async throws -> RemotePage<RemoteReport> {
        try await request("/api/v1/work/reports?page=1&size=\(size)")
    }

    func meetings(size: Int = 100) async throws -> RemotePage<RemoteMeeting> {
        try await request("/api/v1/work/meetings?page=1&size=\(size)")
    }

    func events(size: Int = 200) async throws -> RemotePage<RemoteEvent> {
        try await request("/api/v1/work/events?page=1&size=\(size)")
    }

    func talks(size: Int = 100) async throws -> RemotePage<RemoteTalk> {
        try await request("/api/v1/work/talks?page=1&size=\(size)")
    }

    func candidates(size: Int = 300) async throws -> RemotePage<RemoteCandidate> {
        try await request("/api/v1/resume/candidates?page=1&size=\(size)")
    }

    func jobs(size: Int = 100) async throws -> RemotePage<RemoteJob> {
        try await request("/api/v1/resume/jobs?page=1&size=\(size)")
    }

    func mailAccounts() async throws -> [RemoteMailAccount] {
        try await request("/api/v1/mail/accounts")
    }

    func mailMessages(size: Int = 100) async throws -> RemotePage<RemoteMail> {
        try await request("/api/v1/mail/messages?page=1&size=\(size)")
    }

    func skills() async throws -> [RemoteSkill] {
        try await request("/api/v1/skills")
    }

    func saveSkill(_ s: StewardSkill) async throws {
        struct Body: Encodable {
            let slug: String
            let name: String
            let summary: String
            let whenToUse: String
            let steps: String
            let source: String
            let enabled: Int
            let scope: String
            let tools: String
            let allowLocal: Int
            let template: String
        }
        let body = try JSONEncoder().encode(Body(
            slug: s.slug, name: s.name, summary: s.summary, whenToUse: s.whenToUse,
            steps: s.steps, source: s.source, enabled: s.enabled, scope: s.scope,
            tools: s.tools, allowLocal: s.allowLocal, template: s.template))
        if s.id == 0 {
            try await requestNoContent("/api/v1/skills", method: "POST", body: body)
        } else {
            try await requestNoContent("/api/v1/skills/\(s.id)", method: "PATCH", body: body)
        }
    }

    func deleteSkill(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/skills/\(id)", method: "DELETE")
    }

    func mailDrafts() async throws -> [RemoteMailDraft] {
        try await request("/api/v1/mail/drafts")
    }

    func mailOutbox() async throws -> [RemoteMailOutbox] {
        try await request("/api/v1/mail/outbox")
    }

    func saveMailDraft(_ d: MailDraft) async throws {
        struct Body: Encodable {
            let accountId: Int64
            let toAddr: String
            let subject: String
            let body: String
            let tone: String
            let status: String
        }
        let body = try JSONEncoder().encode(Body(
            accountId: d.accountId, toAddr: d.toAddr, subject: d.subject,
            body: d.body, tone: d.tone, status: d.status))
        if d.id == 0 {
            try await requestNoContent("/api/v1/mail/drafts", method: "POST", body: body)
        } else {
            try await requestNoContent("/api/v1/mail/drafts/\(d.id)", method: "PATCH", body: body)
        }
    }

    func deleteMailDraft(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/mail/drafts/\(id)", method: "DELETE")
    }

    func saveMailOutbox(_ o: MailOutbox) async throws {
        struct Body: Encodable {
            let draftId: Int64
            let accountId: Int64
            let toAddr: String
            let subject: String
            let body: String
            let sendAt: String
            let status: String
        }
        let body = try JSONEncoder().encode(Body(
            draftId: o.draftId, accountId: o.accountId, toAddr: o.toAddr,
            subject: o.subject, body: o.body, sendAt: o.sendAt, status: o.status))
        try await requestNoContent("/api/v1/mail/outbox", method: "POST", body: body)
    }

    func setMailOutboxStatus(_ id: Int64, status: String) async throws {
        struct Body: Encodable { let status: String }
        let body = try JSONEncoder().encode(Body(status: status))
        try await requestNoContent("/api/v1/mail/outbox/\(id)/status", method: "PATCH", body: body)
    }

    func markMailRead(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/mail/messages/\(id)/read", method: "PATCH")
    }

    func syncMailAccount(_ id: Int64) async throws -> Int {
        try await request("/api/v1/mail/accounts/\(id)/sync", method: "POST", timeout: 90)
    }

    /// 各模块并发读取。请求失败时保留上一份快照，避免把故障显示成空列表。
    func snapshot() async throws -> RemoteSnapshot {
        async let p = projects()
        async let t = tasks()
        async let m = members()
        async let r = reports()
        async let mt = meetings()
        async let e = events()
        async let tk = talks()
        async let c = candidates()
        async let j = jobs()
        async let ma = mailAccounts()
        async let mm = mailMessages()
        async let md = mailDrafts()
        async let mo = mailOutbox()
        async let sk = skills()
        return try await RemoteSnapshot(
            projects: p.items, tasks: t, members: m.items, reports: r.items,
            meetings: mt.items, events: e.items, talks: tk.items,
            candidates: c.items, jobs: j.items, mailAccounts: ma,
            mails: mm.items, mailDrafts: md, mailOutbox: mo,
            skills: sk, fetchedAt: Date())
    }

    func decideConfirmation(id: Int64, approve: Bool) async throws -> RemoteConfirmation {
        struct Body: Encodable { let approve: Bool }
        let body = try JSONEncoder().encode(Body(approve: approve))
        return try await request("/api/v1/agent/confirmations/\(id)/decide", method: "POST", body: body)
    }

    /// 采纳 / 忽略对话里的一条管家建议（忽略会由服务端写入长期记忆）。
    func decideSuggestion(id: Int64, accept: Bool) async throws {
        struct Body: Encodable { let accept: Bool }
        let body = try JSONEncoder().encode(Body(accept: accept))
        try await requestNoContent("/api/v1/agent/suggestions/\(id)/decide", method: "POST", body: body)
    }

    /// SSE 对话：事件 session/thinking/tool/delta/confirm.required/suggestion/done/error。
    /// contextType/contextId：用户此刻正在看的对象（mail / task / project），由「交给管家」带入。
    func agentStream(message: String, sessionId: Int64?, model: String?,
                     useKnowledge: Bool? = nil, kbProjectId: Int64? = nil,
                     contextType: String? = nil, contextId: Int64? = nil) -> AsyncThrowingStream<RemoteAgentEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    guard let url = URL(string: baseURL + "/api/v1/agent/chat") else {
                        throw RemoteError.badURL
                    }
                    struct Body: Encodable {
                        let sessionId: Int64?
                        let message: String
                        let model: String?
                        let useKnowledge: Bool?
                        let kbProjectId: Int64?
                        let contextType: String?
                        let contextId: Int64?
                    }
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    req.timeoutInterval = 180
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    if let token, !token.isEmpty {
                        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                    }
                    req.httpBody = try JSONEncoder().encode(Body(
                        sessionId: sessionId, message: message, model: model,
                        useKnowledge: useKnowledge, kbProjectId: kbProjectId,
                        contextType: contextType, contextId: contextId))

                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    guard let http = response as? HTTPURLResponse else { throw RemoteError.http(0) }
                    guard (200..<300).contains(http.statusCode) else {
                        throw RemoteError.http(http.statusCode)
                    }

                    var event = ""
                    var dataLines: [String] = []

                    func flush() {
                        guard !event.isEmpty else { return }
                        var payload: [String: Any] = [:]
                        let raw = dataLines.joined(separator: "\n")
                        if let data = raw.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            payload = obj
                        }
                        continuation.yield(RemoteAgentEvent(name: event, payload: payload))
                        event = ""
                        dataLines = []
                    }

                    // 注意：URLSession 的 bytes.lines 不保留 SSE 的空行分隔符，
                    // 所以不能靠「空行」判断一帧结束——用下一个 event: 行触发上一帧。
                    for try await line in bytes.lines {
                        if line.isEmpty {
                            flush()
                            continue
                        }
                        if line.hasPrefix("event:") {
                            flush()
                            event = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                        }
                    }
                    flush()
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}

// MARK: - 在线写（项目 / 任务，带乐观锁 version）

extension RemoteAPI {

    private struct ProjectBody: Encodable {
        let name: String
        let summary: String
        let status: String
        let owner: String
        let progress: Int
        let startDate: String?
        let dueDate: String?
        let risk: String
    }

    private struct ProjectUpdateBody: Encodable {
        let name: String
        let summary: String
        let status: String
        let owner: String
        let progress: Int
        let startDate: String?
        let dueDate: String?
        let risk: String
        let repoIds: String
        let version: Int64
    }

    private struct TaskBody: Encodable {
        let projectId: Int64
        let title: String
        let detail: String
        let assignee: String
        let status: String
        let priority: String
        let dueDate: String?
        let sort: Int
    }

    private struct TaskUpdateBody: Encodable {
        let title: String
        let detail: String
        let assignee: String
        let status: String
        let priority: String
        let projectId: Int64
        let dueDate: String?
        let sort: Int
        let version: Int64
    }

    private static func dateOrNil(_ value: String) -> String? {
        value.trimmingCharacters(in: .whitespaces).isEmpty ? nil : value
    }

    func createProject(_ p: Project) async throws {
        let body = try JSONEncoder().encode(ProjectBody(
            name: p.name, summary: p.summary, status: p.status, owner: p.owner,
            progress: p.progress, startDate: Self.dateOrNil(p.startDate),
            dueDate: Self.dateOrNil(p.dueDate), risk: p.risk))
        try await requestNoContent("/api/v1/work/projects", method: "POST", body: body)
    }

    func updateProject(_ p: Project, version: Int64) async throws {
        let body = try JSONEncoder().encode(ProjectUpdateBody(
            name: p.name, summary: p.summary, status: p.status, owner: p.owner,
            progress: p.progress, startDate: Self.dateOrNil(p.startDate),
            dueDate: Self.dateOrNil(p.dueDate), risk: p.risk,
            repoIds: p.repoIds, version: version))
        try await requestNoContent("/api/v1/work/projects/\(p.id)", method: "PATCH", body: body)
    }

    func deleteProject(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/work/projects/\(id)", method: "DELETE")
    }

    func createTask(_ t: TaskItem) async throws -> RemoteTask {
        let body = try JSONEncoder().encode(TaskBody(
            projectId: t.projectId, title: t.title, detail: t.detail, assignee: t.assignee,
            status: t.status, priority: t.priority, dueDate: Self.dateOrNil(t.dueDate), sort: t.sort))
        return try await request("/api/v1/work/tasks", method: "POST", body: body)
    }

    func updateTask(_ t: TaskItem, version: Int64) async throws -> RemoteTask {
        let body = try JSONEncoder().encode(TaskUpdateBody(
            title: t.title, detail: t.detail, assignee: t.assignee, status: t.status,
            priority: t.priority, projectId: t.projectId,
            dueDate: Self.dateOrNil(t.dueDate), sort: t.sort, version: version))
        return try await request("/api/v1/work/tasks/\(t.id)", method: "PATCH", body: body)
    }

    func patchTaskStatus(id: Int64, status: String, sort: Int, version: Int64) async throws {
        struct Body: Encodable {
            let status: String
            let sort: Int
            let version: Int64
        }
        let body = try JSONEncoder().encode(Body(status: status, sort: sort, version: version))
        try await requestNoContent("/api/v1/work/tasks/\(id)", method: "PATCH", body: body)
    }

    func deleteTask(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/work/tasks/\(id)", method: "DELETE")
    }
}

// MARK: - 会话列表与消息

struct RemoteChatSession: Decodable, Identifiable {
    let id: Int64
    let title: String
    let updatedAt: String?
    /// 服务端是否已把更早的对话压缩成摘要
    let compacted: Bool?
}

struct RemoteChatMessage: Decodable, Identifiable {
    let id: Int64
    let role: String
    let content: String
    let createdAt: String?
    let confirmId: Int64?
    let confirmTool: String?
    let confirmArgs: String?
}

extension RemoteAPI {
    func chatSessions() async throws -> [RemoteChatSession] {
        try await request("/api/v1/agent/sessions")
    }

    func chatMessages(sessionId: Int64) async throws -> [RemoteChatMessage] {
        try await request("/api/v1/agent/sessions/\(sessionId)/messages")
    }

    func deleteChatSession(sessionId: Int64) async throws {
        try await requestNoContent("/api/v1/agent/sessions/\(sessionId)", method: "DELETE")
    }

    func renameChatSession(sessionId: Int64, title: String) async throws {
        struct Body: Encodable { let title: String }
        let body = try JSONEncoder().encode(Body(title: title))
        try await requestNoContent("/api/v1/agent/sessions/\(sessionId)", method: "PATCH", body: body)
    }
}

// MARK: - 设置（服务端 sys_setting）

extension RemoteAPI {
    func settings(scope: String = "client") async throws -> [String: String] {
        try await request("/api/v1/settings?scope=\(scope)")
    }

    func pushSettings(_ items: [String: String], scope: String = "client") async throws {
        struct Body: Encodable {
            let scope: String
            let items: [String: String]
        }
        let body = try JSONEncoder().encode(Body(scope: scope, items: items))
        try await requestNoContent("/api/v1/settings/bulk", method: "POST", body: body)
    }
}

// MARK: - 汇报 / 会议 / 日程 / 沟通 在线写

extension RemoteAPI {

    private struct ReportBody: Encodable {
        let memberId: Int64
        let kind: String
        let title: String
        let content: String
        let reportDate: String?
    }

    private struct MeetingBody: Encodable {
        let title: String
        let meetDate: String?
        let attendees: String
        let minutes: String
    }

    private struct EventBody: Encodable {
        let title: String
        let startAt: String?
        let endAt: String?
        let type: String
        let place: String
        let note: String
    }

    private struct TalkBody: Encodable {
        let memberId: Int64
        let title: String
        let content: String
        let talkDate: String?
    }

    private static func optDate(_ v: String) -> String? {
        v.trimmingCharacters(in: .whitespaces).isEmpty ? nil : v
    }

    /// 服务端 startAt/endAt 是 OffsetDateTime，必须带时区；本地存的 "yyyy-MM-dd HH:mm" 要补 +08:00。
    private static func offsetDate(_ v: String) -> String? {
        let trimmed = v.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        if trimmed.hasSuffix("Z") || trimmed.contains("+") { return trimmed }
        let zone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone.current
        let inFormatter = DateFormatter()
        inFormatter.locale = Locale(identifier: "en_US_POSIX")
        inFormatter.timeZone = zone
        for pattern in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss"] {
            inFormatter.dateFormat = pattern
            if let date = inFormatter.date(from: trimmed) {
                let out = DateFormatter()
                out.locale = Locale(identifier: "en_US_POSIX")
                out.timeZone = zone
                out.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXX"
                return out.string(from: date)
            }
        }
        if trimmed.count == 19 { return trimmed + "+08:00" }
        return trimmed
    }

    func createReport(_ r: ReportItem) async throws {
        let body = try JSONEncoder().encode(ReportBody(
            memberId: r.memberId, kind: r.kind, title: r.title, content: r.content,
            reportDate: Self.optDate(r.reportDate)))
        try await requestNoContent("/api/v1/work/reports", method: "POST", body: body)
    }

    func updateReport(_ r: ReportItem) async throws {
        let body = try JSONEncoder().encode(ReportBody(
            memberId: r.memberId, kind: r.kind, title: r.title, content: r.content,
            reportDate: Self.optDate(r.reportDate)))
        try await requestNoContent("/api/v1/work/reports/\(r.id)", method: "PATCH", body: body)
    }

    func deleteReport(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/work/reports/\(id)", method: "DELETE")
    }

    func createMeeting(_ m: MeetingItem) async throws {
        let body = try JSONEncoder().encode(MeetingBody(
            title: m.title, meetDate: Self.optDate(m.meetDate), attendees: m.attendees, minutes: m.minutes))
        try await requestNoContent("/api/v1/work/meetings", method: "POST", body: body)
    }

    func updateMeeting(_ m: MeetingItem) async throws {
        let body = try JSONEncoder().encode(MeetingBody(
            title: m.title, meetDate: Self.optDate(m.meetDate), attendees: m.attendees, minutes: m.minutes))
        try await requestNoContent("/api/v1/work/meetings/\(m.id)", method: "PATCH", body: body)
    }

    func deleteMeeting(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/work/meetings/\(id)", method: "DELETE")
    }

    func createEvent(_ e: EventItem) async throws {
        let body = try JSONEncoder().encode(EventBody(
            title: e.title, startAt: Self.offsetDate(e.startAt), endAt: Self.offsetDate(e.endAt),
            type: e.type, place: e.place, note: e.note))
        try await requestNoContent("/api/v1/work/events", method: "POST", body: body)
    }

    func updateEvent(_ e: EventItem) async throws {
        let body = try JSONEncoder().encode(EventBody(
            title: e.title, startAt: Self.offsetDate(e.startAt), endAt: Self.offsetDate(e.endAt),
            type: e.type, place: e.place, note: e.note))
        try await requestNoContent("/api/v1/work/events/\(e.id)", method: "PATCH", body: body)
    }

    func deleteEvent(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/work/events/\(id)", method: "DELETE")
    }

    func createTalk(_ t: TalkItem) async throws {
        let body = try JSONEncoder().encode(TalkBody(
            memberId: t.memberId,
            title: "1on1 · \(t.talkDate.isEmpty ? "今天" : t.talkDate)",
            content: t.summary,
            talkDate: Self.optDate(t.talkDate)))
        try await requestNoContent("/api/v1/work/talks", method: "POST", body: body)
    }

    func updateTalk(_ t: TalkItem) async throws {
        let body = try JSONEncoder().encode(TalkBody(
            memberId: t.memberId,
            title: "1on1 · \(t.talkDate.isEmpty ? "今天" : t.talkDate)",
            content: t.summary,
            talkDate: Self.optDate(t.talkDate)))
        try await requestNoContent("/api/v1/work/talks/\(t.id)", method: "PATCH", body: body)
    }

    func deleteTalk(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/work/talks/\(id)", method: "DELETE")
    }

    // MARK: 邮箱账户

    private struct MailAccountBody: Encodable {
        let provider: String
        let address: String
        let displayName: String
        let enabled: Int
        let imapHost: String
        let imapPort: Int
        let imapTls: Int
        let imapUser: String
        let imapPass: String?
        let smtpHost: String
        let smtpPort: Int
        let smtpTls: Int
        let smtpUser: String
        let smtpPass: String?
        let syncLimit: Int
    }

    func createMailAccount(_ a: MailAccount) async throws {
        let body = try JSONEncoder().encode(MailAccountBody(
            provider: a.provider, address: a.address, displayName: a.displayName, enabled: a.enabled,
            imapHost: a.imapHost, imapPort: a.imapPort, imapTls: a.imapTLS, imapUser: a.imapUser,
            imapPass: a.imapPass.isEmpty ? nil : a.imapPass,
            smtpHost: a.smtpHost, smtpPort: a.smtpPort, smtpTls: a.smtpTLS, smtpUser: a.smtpUser,
            smtpPass: a.smtpPass.isEmpty ? nil : a.smtpPass, syncLimit: a.syncLimit))
        try await requestNoContent("/api/v1/mail/accounts", method: "POST", body: body)
    }

    func updateMailAccount(_ a: MailAccount) async throws {
        let body = try JSONEncoder().encode(MailAccountBody(
            provider: a.provider, address: a.address, displayName: a.displayName, enabled: a.enabled,
            imapHost: a.imapHost, imapPort: a.imapPort, imapTls: a.imapTLS, imapUser: a.imapUser,
            imapPass: a.imapPass.isEmpty ? nil : a.imapPass,
            smtpHost: a.smtpHost, smtpPort: a.smtpPort, smtpTls: a.smtpTLS, smtpUser: a.smtpUser,
            smtpPass: a.smtpPass.isEmpty ? nil : a.smtpPass, syncLimit: a.syncLimit))
        try await requestNoContent("/api/v1/mail/accounts/\(a.id)", method: "PATCH", body: body)
    }

    func deleteMailAccount(_ id: Int64) async throws {
        try await requestNoContent("/api/v1/mail/accounts/\(id)", method: "DELETE")
    }
}

// MARK: - AI / 飞书配置（服务端 ai_config / feishu_config）

struct RemoteAiConfig: Decodable {
    let baseUrl: String?
    let model: String?
    let hasApiKey: Bool?
    let enabled: Int?
}

struct RemoteFeishuConfig: Decodable {
    let appId: String?
    let hasAppSecret: Bool?
    let chatMap: String?
    let enabled: Int?
}

// MARK: - 知识库 embedding 配置（设置页「知识库 / 向量检索」）

struct RemoteKbEmbeddingConfig: Decodable {
    let enabled: Bool?
    let baseUrl: String?
    let model: String?
    let dimensions: Int?
    let path: String?
    let hasApiKey: Bool?
    let ready: Bool?
    let chunks: Int?
    let embedded: Int?
}

extension RemoteAPI {
    func kbEmbeddingConfig() async throws -> RemoteKbEmbeddingConfig {
        try await request("/api/v1/kb/embedding")
    }

    func saveKbEmbeddingConfig(enabled: Bool, baseUrl: String, model: String,
                               dimensions: Int, apiKey: String?) async throws -> RemoteKbEmbeddingConfig {
        struct Body: Encodable {
            let enabled: Bool
            let baseUrl: String
            let model: String
            let dimensions: Int
            let apiKey: String?
        }
        let body = try JSONEncoder().encode(Body(
            enabled: enabled, baseUrl: baseUrl, model: model, dimensions: dimensions,
            apiKey: (apiKey?.isEmpty ?? true) ? nil : apiKey))
        return try await request("/api/v1/kb/embedding", method: "PUT", body: body)
    }

    func testKbEmbedding() async throws -> Int {
        struct Response: Decodable { let dimensions: Int? }
        let body = Data("{}".utf8)
        let r: Response = try await request("/api/v1/kb/embedding/test", method: "POST", body: body)
        return r.dimensions ?? 0
    }

    func reindexKbAll() async throws -> Int {
        try await request("/api/v1/kb/reindex-all", method: "POST")
    }
}

extension RemoteAPI {
    func aiConfig() async throws -> RemoteAiConfig {
        try await request("/api/v1/ai/config")
    }

    func saveAIConfig(baseUrl: String, model: String, apiKey: String?, enabled: Int) async throws -> RemoteAiConfig {
        struct Body: Encodable {
            let baseUrl: String
            let model: String
            let apiKey: String?
            let enabled: Int
        }
        let body = try JSONEncoder().encode(Body(
            baseUrl: baseUrl, model: model,
            apiKey: (apiKey?.isEmpty ?? true) ? nil : apiKey, enabled: enabled))
        return try await request("/api/v1/ai/config", method: "PUT", body: body)
    }

    func feishuConfig() async throws -> RemoteFeishuConfig {
        try await request("/api/v1/ai/feishu")
    }

    func saveFeishuConfig(appId: String, appSecret: String?, chatMap: String, enabled: Int) async throws -> RemoteFeishuConfig {
        struct Body: Encodable {
            let appId: String
            let appSecret: String?
            let chatMap: String
            let enabled: Int
        }
        let body = try JSONEncoder().encode(Body(
            appId: appId, appSecret: (appSecret?.isEmpty ?? true) ? nil : appSecret,
            chatMap: chatMap, enabled: enabled))
        return try await request("/api/v1/ai/feishu", method: "PUT", body: body)
    }
}

// MARK: - 发信（服务端 SMTP）

extension RemoteAPI {
    func sendMail(accountId: Int64, to: String, cc: String, subject: String, body: String, htmlBody: String?) async throws {
        struct Body: Encodable {
            let accountId: Int64
            let to: String
            let cc: String
            let subject: String
            let body: String
            let htmlBody: String?
        }
        let data = try JSONEncoder().encode(Body(
            accountId: accountId, to: to, cc: cc, subject: subject, body: body,
            htmlBody: (htmlBody?.isEmpty ?? true) ? nil : htmlBody))
        try await requestNoContent("/api/v1/mail/send", method: "POST", body: data)
    }
}

// MARK: - 知识库（项目归属 + 上传）

extension RemoteAPI {
    func kbDocuments(projectId: Int64?) async throws -> [RemoteKbDocument] {
        var path = "/api/v1/kb/documents?size=200&ownedOnly=true"
        if let projectId { path += "&projectId=\(projectId)" }
        let page: RemotePage<RemoteKbDocument> = try await request(path)
        return page.items
    }

    /// 单份文档详情：列表接口只回 200 字摘要，预览要排版就必须再取全文。
    func kbDocument(id: Int64) async throws -> RemoteKbDocument {
        try await request("/api/v1/kb/documents/\(id)")
    }

    func setKbDocumentProject(id: Int64, projectId: Int64?) async throws {
        struct Body: Encodable { let projectId: Int64? }
        let body = try JSONEncoder().encode(Body(projectId: projectId))
        try await requestNoContent("/api/v1/kb/documents/\(id)/project", method: "PATCH", body: body)
    }

    func uploadKbDocument(projectId: Int64?, fileURL: URL) async throws {
        guard let url = URL(string: baseURL + "/api/v1/kb/documents/upload") else {
            throw RemoteError.badURL
        }
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }
        if let projectId {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"projectId\"\r\n\r\n\(projectId)\r\n")
        }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileURL.lastPathComponent)\"\r\n")
        append("Content-Type: application/octet-stream\r\n\r\n")
        body.append(try Data(contentsOf: fileURL))
        append("\r\n--\(boundary)--\r\n")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = body
        let (data, resp) = try await URLSession.shared.data(for: request)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw RemoteError.http((resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let envelope = try JSONDecoder().decode(Envelope<NoContent>.self, from: data)
        guard envelope.code == 0 else { throw RemoteError.business(envelope.code, envelope.message) }
    }
}
