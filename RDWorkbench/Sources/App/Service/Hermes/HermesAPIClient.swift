// Hermes 本机 API 客户端（走 gateway 的 OpenAI 兼容 API server）。
//
// 定位：App 不再嵌 Hermes 的网页，只按需调用这几组接口——
//   会话：/api/sessions、/api/sessions/{id}/messages
//   对话：/v1/runs + /v1/runs/{id}/events（SSE）+ approval/stop
//   定时：/api/jobs CRUD + pause/resume/run
//
// 认证：从 ~/.hermes/.env 读 API_SERVER_KEY（与 gateway 同一份），不落库、不进日志。
// 维护注意：事件名与字段以 Hermes 0.22.5 的 wire format 为准（event/delta/tool/preview/choices）。

import Foundation

// MARK: - 模型

struct HermesSession: Identifiable, Decodable, Hashable {
    let id: String
    let title: String?
    let preview: String?
    let source: String?
    let messageCount: Int?
    let lastActive: Double?

    enum CodingKeys: String, CodingKey {
        case id, title, preview, source
        case messageCount = "message_count"
        case lastActive = "last_active"
    }

    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        if let preview, !preview.isEmpty { return String(preview.prefix(32)) }
        return "新会话"
    }
}

struct HermesMessage: Identifiable, Decodable, Hashable {
    let id: Int64
    let role: String
    let content: String?
    let timestamp: Double?
    let toolName: String?
    let displayKind: String?

    enum CodingKeys: String, CodingKey {
        case id, role, content, timestamp
        case toolName = "tool_name"
        case displayKind = "display_kind"
    }

    var isVisible: Bool {
        guard (content ?? "").isEmpty == false else { return false }
        if role == "user" { return true }
        return role == "assistant" && displayKind == nil
    }
}

struct HermesJob: Identifiable, Decodable, Hashable {
    struct Schedule: Decodable, Hashable {
        let expr: String?
        let display: String?
    }

    let id: String
    let name: String
    let prompt: String?
    let schedule: Schedule?
    let scheduleDisplay: String?
    let enabled: Bool?
    let state: String?
    let nextRunAt: String?
    let lastRunAt: String?
    let lastStatus: String?
    let pausedReason: String?

    enum CodingKeys: String, CodingKey {
        case id, name, prompt, schedule, enabled, state
        case scheduleDisplay = "schedule_display"
        case nextRunAt = "next_run_at"
        case lastRunAt = "last_run_at"
        case lastStatus = "last_status"
        case pausedReason = "paused_reason"
    }

    var isPaused: Bool { state == "paused" || pausedReason != nil || enabled == false }
    var scheduleText: String { schedule?.display ?? scheduleDisplay ?? "—" }
}

struct HermesEvent: Decodable {
    let event: String
    let delta: String?
    let output: String?
    let tool: String?
    let preview: String?
    let error: Bool?
    let command: String?
    let description: String?
    let choices: [String]?
    let requestId: String?

    enum CodingKeys: String, CodingKey {
        case event, delta, output, tool, preview, error, command, description, choices
        case requestId = "request_id"
    }
}

private struct HermesList<T: Decodable>: Decodable { let data: [T] }
private struct HermesJobsEnvelope: Decodable { let jobs: [HermesJob] }
private struct HermesSessionEnvelope: Decodable { let session: HermesSession }
private struct HermesJobEnvelope: Decodable { let job: HermesJob }
struct HermesPendingControl: Decodable {
    let kind: String?
    let promptId: String?
    let executionGeneration: Int?
    let choices: [String]?
    let command: String?
    let description: String?

    enum CodingKeys: String, CodingKey {
        case kind, choices, command, description
        case promptId = "prompt_id"
        case executionGeneration = "execution_generation"
    }
}

struct HermesRunStatus: Decodable {
    let status: String?
    let executionGeneration: Int?
    let pendingControls: [HermesPendingControl]?

    enum CodingKeys: String, CodingKey {
        case status
        case executionGeneration = "execution_generation"
        case pendingControls = "pending_controls"
    }
}

private struct HermesRunEnvelope: Decodable { let runId: String
    enum CodingKeys: String, CodingKey { case runId = "run_id" }
}

// MARK: - 客户端

final class HermesAPIClient {
    static let shared = HermesAPIClient()

    let baseURL = URL(string: "http://127.0.0.1:8642")!
    private(set) var apiKey: String = ""

    private init() {
        apiKey = Self.loadKey()
    }

    var isConfigured: Bool { !apiKey.isEmpty }

    static func loadKey() -> String {
        if let env = ProcessInfo.processInfo.environment["API_SERVER_KEY"], !env.isEmpty {
            return env
        }
        let path = NSHomeDirectory() + "/.hermes/.env"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("API_SERVER_KEY=") else { continue }
            let value = trimmed.dropFirst("API_SERVER_KEY=".count)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return value
        }
        return ""
    }

    func healthy() async -> Bool {
        guard !apiKey.isEmpty else { return false }
        var request = URLRequest(url: baseURL.appendingPathComponent("health"))
        request.timeoutInterval = 1.5
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    // MARK: 会话

    func sessions(limit: Int = 60) async throws -> [HermesSession] {
        let list: HermesList<HermesSession> = try await get(
            "/api/sessions",
            query: [URLQueryItem(name: "limit", value: String(limit))])
        return list.data
    }

    func createSession(title: String? = nil) async throws -> HermesSession {
        var body: [String: Any] = [:]
        if let title, !title.isEmpty { body["title"] = title }
        let envelope: HermesSessionEnvelope = try await post("/api/sessions", body: body)
        return envelope.session
    }

    func messages(sessionID: String) async throws -> [HermesMessage] {
        let list: HermesList<HermesMessage> = try await get("/api/sessions/\(sessionID)/messages")
        return list.data
    }

    func renameSession(_ id: String, title: String) async throws -> HermesSession {
        let envelope: HermesSessionEnvelope = try await patch("/api/sessions/\(id)", body: ["title": title])
        return envelope.session
    }

    func deleteSession(_ id: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/sessions/\(id)"))
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.check(response, data: data)
    }

    // MARK: 对话

    func createRun(input: String, sessionID: String) async throws -> String {
        let envelope: HermesRunEnvelope = try await post(
            "/v1/runs", body: ["input": input, "session_id": sessionID])
        return envelope.runId
    }

    func stopRun(_ runID: String) async {
        _ = try? await postRaw("/v1/runs/\(runID)/stop", body: [:])
    }

    func runStatus(runID: String) async throws -> HermesRunStatus {
        try await get("/v1/runs/\(runID)")
    }

    /// 审批必须带 request_id + execution_generation（canonical 模式要求恰好这三个字段）。
    /// SSE 的 approval.request 事件不一定带这两个值，所以先查一次 run 状态补全。
    func approve(runID: String, choice: String, requestID: String?) async throws {
        var body: [String: Any] = ["choice": choice]
        if let status = try? await runStatus(runID: runID),
           let pending = status.pendingControls?.first(where: { $0.kind == "approval" }) {
            let promptId = pending.promptId ?? requestID
            let generation = pending.executionGeneration ?? status.executionGeneration
            if let promptId, !promptId.isEmpty { body["request_id"] = promptId }
            if let generation { body["execution_generation"] = generation }
        } else if let requestID, !requestID.isEmpty {
            body["request_id"] = requestID
        }
        _ = try await postRaw("/v1/runs/\(runID)/approval", body: body)
    }

    /// SSE：`data: {...}` 每行一个事件；注释行（`: keepalive`）忽略。
    func runEvents(runID: String) -> AsyncThrowingStream<HermesEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = URLRequest(url: baseURL.appendingPathComponent("v1/runs/\(runID)/events"))
                    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw HermesAPIError.http((response as? HTTPURLResponse)?.statusCode ?? -1, "事件流连接失败")
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let data = payload.data(using: .utf8),
                              let event = try? JSONDecoder().decode(HermesEvent.self, from: data) else { continue }
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: 定时

    func jobs() async throws -> [HermesJob] {
        let envelope: HermesJobsEnvelope = try await get("/api/jobs")
        return envelope.jobs
    }

    func createJob(name: String, schedule: String, prompt: String) async throws -> HermesJob {
        let envelope: HermesJobEnvelope = try await post("/api/jobs", body: [
            "name": name, "schedule": schedule, "prompt": prompt, "deliver": "local",
        ])
        return envelope.job
    }

    func jobAction(_ id: String, _ action: String) async throws {
        _ = try await postRaw("/api/jobs/\(id)/\(action)", body: [:])
    }

    func deleteJob(_ id: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/jobs/\(id)"))
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        try Self.check(response, data: nil)
    }

    // MARK: HTTP

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.check(response, data: data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func post<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        let data = try await postRaw(path, body: body).data
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func patch<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "PATCH"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.check(response, data: data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    @discardableResult
    private func postRaw(_ path: String, body: [String: Any]) async throws -> (data: Data, response: HTTPURLResponse) {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.check(response, data: data)
        return (data, response as! HTTPURLResponse)
    }

    private static func check(_ response: URLResponse, data: Data?) throws {
        guard let http = response as? HTTPURLResponse else {
            throw HermesAPIError.http(-1, "没有 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            throw HermesAPIError.http(http.statusCode, String(text.prefix(400)))
        }
    }
}

enum HermesAPIError: LocalizedError {
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .http(let code, let message): return "Hermes API \(code)：\(message)"
        }
    }
}
