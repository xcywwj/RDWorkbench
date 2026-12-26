// AI 服务客户端：全工程所有模型调用的唯一出口（OpenAI 兼容的 /v1/chat/completions）。
//
// 分层：Service/AI 的最底层，只依赖本地配置（AIConfig 存在 DB），不认识业务数据也不做界面提示。
// 维护注意：正式回答在 content、思考在 reasoning_content，两处都要读，否则会误判「返回为空」；
// 流式解析是手写的 SSE 行解析（只认 data: 与 [DONE]），换网关先在这里加容错；
// tool_calls 在 SSE 里按 index 分片下发，必须累积完再一次性发事件，否则参数不全。

import Foundation

enum AIError: LocalizedError {
    case invalidURL
    case http(Int, String)
    case emptyResponse
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "AI 服务地址无效"
        case .http(let code, let msg): return "HTTP \(code)：\(msg)"
        case .emptyResponse: return "模型返回为空（可能是 max_tokens 被推理过程耗尽，可到设置里调大）"
        case .notConfigured: return "尚未配置 AI 服务，请先到「AI 助手 → 服务配置」填写地址与密钥"
        }
    }
}

struct AIConfig {
    /// 默认就走本机 Hermes API server；旧的 1ai 不再作为默认。
    var baseURL: String = "http://127.0.0.1:8642/v1"
    var apiKey: String = ""
    var model: String = "hermes-agent"
    var maxTokens: Int = 4096
    /// Hermes 会话 ID：固定成一段对话，Hermes 才能看到完整记录并积累记忆。
    var sessionID: String = "workbench-app"
}

struct AIResult {
    let content: String
    let totalTokens: Int
    let duration: TimeInterval
    let model: String
}

/// 流式返回的片段类型（推理模型会先输出 thinking，再输出正式 content）
enum AIStreamChunk {
    case thinking(String)
    case text(String)
    case usage(Int)
}

// MARK: - 结构化工具调用（对齐 OpenAI function calling 协议）

/// 流式工具回合的事件：思考与正文照常逐段流出，工具调用在流结束时一次性给出
enum AIStreamEvent {
    case thinking(String)
    case text(String)
    case toolCalls([AIToolCall])
    case usage(Int)
}

/// 一个工具的定义（JSON Schema 描述参数）
struct AIToolSpec {
    let name: String
    let description: String
    /// JSON Schema，形如 ["type":"object","properties":[…],"required":[…]]
    let parameters: [String: Any]

    func json() -> [String: Any] {
        ["type": "function",
         "function": ["name": name, "description": description, "parameters": parameters]]
    }
}

/// 模型要求调用的一次工具
struct AIToolCall {
    let id: String
    let name: String
    /// 原始 JSON 字符串（模型可能输出非法 JSON，交给执行侧容错解析）
    let arguments: String

    func args() -> [String: String] {
        guard let data = arguments.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in obj {
            switch v {
            case let s as String: out[k] = s
            case let n as NSNumber: out[k] = n.stringValue
            case let b as Bool: out[k] = b ? "true" : "false"
            default: break
            }
        }
        return out
    }
}

/// 对话里的一轮消息（支持 assistant 的 tool_calls 与 tool 的结果回传）
struct AIChatMsg {
    enum Role: String { case system, user, assistant, tool }

    let role: Role
    let content: String
    /// role == .tool 时必带，对应 assistant 那次 tool_call 的 id
    let toolCallID: String?
    /// role == .tool 时用于标注工具名，部分网关需要
    let name: String?
    /// role == .assistant 且模型要调工具时
    let toolCalls: [AIToolCall]?

    init(role: Role, content: String, toolCallID: String? = nil,
         name: String? = nil, toolCalls: [AIToolCall]? = nil) {
        self.role = role
        self.content = content
        self.toolCallID = toolCallID
        self.name = name
        self.toolCalls = toolCalls
    }

    func json() -> [String: Any] {
        var d: [String: Any] = ["role": role.rawValue, "content": content]
        if let id = toolCallID { d["tool_call_id"] = id }
        if let n = name { d["name"] = n }
        if let calls = toolCalls, !calls.isEmpty {
            d["tool_calls"] = calls.map { c -> [String: Any] in
                ["id": c.id, "type": "function",
                 "function": ["name": c.name, "arguments": c.arguments]]
            }
        }
        return d
    }
}

/// 一次对话回合的完整结果
struct AIReply {
    let thinking: String
    let content: String
    let toolCalls: [AIToolCall]
    let totalTokens: Int
    let model: String
    let duration: TimeInterval

    var wantsTools: Bool { !toolCalls.isEmpty }
}

enum AIClient {
    /// 统一 AI 入口：App 的所有生成都走本机 Hermes API server，
    /// 固定会话键让 Hermes 能按同一段对话留记录、积累记忆。
    // MARK: 配置（存本地库，不进源代码）

    static func loadConfig() -> AIConfig {
        let db = DB.shared
        var c = AIConfig()
        if let b = db.metaGet("ai_base_url"), !b.isEmpty { c.baseURL = b }
        c.apiKey = db.metaGet("ai_api_key") ?? ""
        if let m = db.metaGet("ai_model"), !m.isEmpty { c.model = m }
        if let t = db.metaGet("ai_max_tokens"), let v = Int(t), v > 0 { c.maxTokens = v }
        if let sid = db.metaGet("ai_session_id"), !sid.isEmpty { c.sessionID = sid }
        return c
    }

    static func saveConfig(_ c: AIConfig) {
        DB.shared.metaSet("ai_base_url", c.baseURL)
        DB.shared.metaSet("ai_api_key", c.apiKey)
        DB.shared.metaSet("ai_model", c.model)
        DB.shared.metaSet("ai_max_tokens", String(c.maxTokens))
        DB.shared.metaSet("ai_session_id", c.sessionID)
    }

    /// 统一把用户填的 base 补成 `…/v1`：服务配置里允许只填根地址或带尾斜杠，
    /// 两种写法都要能拼出同一个 /chat/completions，避免"地址填对了却 404"。
    private static func normalized(_ base: String) -> String {
        var s = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix("/v1") { return s }
        return s + "/v1"
    }

    // MARK: 对话

    static func chat(system: String, user: String, model: String? = nil,
                     maxTokens: Int? = nil, temperature: Double? = nil) async throws -> AIResult {
        let cfg = loadConfig()
        if cfg.apiKey.isEmpty { throw AIError.notConfigured }
        let useModel = (model?.isEmpty ?? true) ? cfg.model : model!
        let tokens = maxTokens ?? cfg.maxTokens

        guard let url = URL(string: "\(normalized(cfg.baseURL))/chat/completions") else { throw AIError.invalidURL }
        var req = URLRequest(url: url, timeoutInterval: 180)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        if !cfg.sessionID.isEmpty { req.setValue(cfg.sessionID, forHTTPHeaderField: "X-Hermes-Session-Id") }

        var messages: [[String: String]] = []
        if !system.isEmpty { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": user])
        var body: [String: Any] = ["model": useModel, "messages": messages, "max_tokens": tokens]
        if let t = temperature { body["temperature"] = t }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let start = Date()
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw AIError.http(http.statusCode, String(msg.prefix(120)))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AIError.emptyResponse
        }
        // deepseek-v4-flash 是推理模型：正式回答在 content，思维过程在 reasoning_content
        var content = (message["content"] as? String) ?? ""
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            content = (message["reasoning_content"] as? String) ?? ""
        }
        if content.isEmpty { throw AIError.emptyResponse }
        let usage = json["usage"] as? [String: Any]
        let total = usage?["total_tokens"] as? Int ?? 0
        return AIResult(content: content, totalTokens: total, duration: Date().timeIntervalSince(start), model: useModel)
    }

    // MARK: 工具调用回合（非流式，用于「取数 → 再答」的中间轮）

    /// 带工具定义的对话回合。返回思考过程、正文，以及模型要求调用的工具列表。
    /// - Note: 工具轮不流式，是因为工具调用需要先完整拿到参数才能执行；
    ///   最后一轮（模型不再要工具）走 streamMessages 流式输出给用户。
    static func chatTurn(messages: [AIChatMsg], tools: [AIToolSpec],
                         model: String? = nil, maxTokens: Int? = nil,
                         temperature: Double? = nil) async throws -> AIReply {
        let cfg = loadConfig()
        if cfg.apiKey.isEmpty { throw AIError.notConfigured }
        let useModel = (model?.isEmpty ?? true) ? cfg.model : model!
        guard let url = URL(string: "\(normalized(cfg.baseURL))/chat/completions") else { throw AIError.invalidURL }
        var req = URLRequest(url: url, timeoutInterval: 180)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        if !cfg.sessionID.isEmpty { req.setValue(cfg.sessionID, forHTTPHeaderField: "X-Hermes-Session-Id") }

        var body: [String: Any] = ["model": useModel,
                                   "messages": messages.map { $0.json() },
                                   "max_tokens": maxTokens ?? cfg.maxTokens]
        if !tools.isEmpty { body["tools"] = tools.map { $0.json() } }
        if let t = temperature { body["temperature"] = t }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let start = Date()
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? ""
            throw AIError.http(http.statusCode, String(msg.prefix(200)))
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AIError.emptyResponse
        }
        let thinking = (message["reasoning_content"] as? String) ?? ""
        let content = (message["content"] as? String) ?? ""

        var calls: [AIToolCall] = []
        if let raw = message["tool_calls"] as? [[String: Any]] {
            for c in raw {
                guard let id = c["id"] as? String,
                      let fn = c["function"] as? [String: Any],
                      let name = fn["name"] as? String else { continue }
                let args = (fn["arguments"] as? String) ?? "{}"
                calls.append(AIToolCall(id: id, name: name, arguments: args))
            }
        }
        let usage = json["usage"] as? [String: Any]
        let total = usage?["total_tokens"] as? Int ?? 0
        return AIReply(thinking: thinking, content: content, toolCalls: calls,
                       totalTokens: total, model: useModel,
                       duration: Date().timeIntervalSince(start))
    }

    /// 探测当前模型/网关是否支持 function calling（不支持时内核回退到文本动作块）。
    /// 为什么用「真的发一次工具调用」而不是看文档/模型名：网关各家的兼容层不一样，
    /// 唯一可信的判据是它愿不愿意按协议回 tool_calls；代价是多一次很小的请求，所以结果要缓存。
    static func supportsTools() async -> Bool {
        let probe = [AIToolSpec(name: "ping",
                                description: "返回固定字符串 pong，用于探测工具调用能力",
                                parameters: ["type": "object", "properties": [:], "required": []] as [String: Any])]
        do {
            let r = try await chatTurn(messages: [AIChatMsg(role: .user, content: "调用 ping 工具")],
                                       tools: probe, maxTokens: 256)
            return r.wantsTools
        } catch {
            return false
        }
    }

    // MARK: 流式对话（SSE）

    /// 手写 SSE 解析而不是引第三方库：网关返回的 data 行可能是「正文 / 思考 / usage / [DONE]」四种，
    /// 我们用得到的只有前三种，行格式坏了就直接跳过（网络抖动不该让整轮对话失败）。
    /// usage 通常只在最后一个 chunk 带，读到它要 continue——那个 chunk 没有 choices，别当解析失败。
    /// 流式输出（消息数组版：工具闭环的最后一轮 / 多轮对话都走这里）
    static func streamMessages(_ messages: [AIChatMsg], model: String? = nil,
                       maxTokens: Int? = nil, temperature: Double? = nil) -> AsyncThrowingStream<AIStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let cfg = loadConfig()
                    if cfg.apiKey.isEmpty { throw AIError.notConfigured }
                    let useModel = (model?.isEmpty ?? true) ? cfg.model : model!
                    guard let url = URL(string: "\(normalized(cfg.baseURL))/chat/completions") else { throw AIError.invalidURL }
                    var req = URLRequest(url: url, timeoutInterval: 300)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        if !cfg.sessionID.isEmpty { req.setValue(cfg.sessionID, forHTTPHeaderField: "X-Hermes-Session-Id") }
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    var body: [String: Any] = ["model": useModel, "messages": messages.map { $0.json() },
                                               "max_tokens": maxTokens ?? cfg.maxTokens, "stream": true]
                    if let t = temperature { body["temperature"] = t }
                    req.httpBody = try JSONSerialization.data(withJSONObject: body)

                    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                    if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        var msg = ""
                        for try await line in bytes.lines { msg += line }
                        throw AIError.http(http.statusCode, String(msg.prefix(120)))
                    }
                    for try await rawLine in bytes.lines {
                        if Task.isCancelled { break }
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let data = payload.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                        // 部分网关在最后一个 chunk 带 usage
                        if let u = json["usage"] as? [String: Any],
                           let total = u["total_tokens"] as? Int, total > 0 {
                            continuation.yield(.usage(total))
                            continue
                        }
                        guard let choices = json["choices"] as? [[String: Any]],
                              let first = choices.first,
                              let delta = first["delta"] as? [String: Any] else { continue }
                        if let rc = delta["reasoning_content"] as? String, !rc.isEmpty {
                            continuation.yield(.thinking(rc))
                        }
                        if let ct = delta["content"] as? String, !ct.isEmpty {
                            continuation.yield(.text(ct))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: 流式工具回合：文本照常流式，工具调用在流结束时一次性给出

    static func streamTurn(messages: [AIChatMsg], tools: [AIToolSpec],
                           model: String? = nil, maxTokens: Int? = nil,
                           temperature: Double? = nil) -> AsyncThrowingStream<AIStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let cfg = loadConfig()
                    if cfg.apiKey.isEmpty { throw AIError.notConfigured }
                    let useModel = (model?.isEmpty ?? true) ? cfg.model : model!
                    guard let url = URL(string: "\(normalized(cfg.baseURL))/chat/completions") else { throw AIError.invalidURL }
                    var req = URLRequest(url: url, timeoutInterval: 300)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        if !cfg.sessionID.isEmpty { req.setValue(cfg.sessionID, forHTTPHeaderField: "X-Hermes-Session-Id") }
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    var body: [String: Any] = ["model": useModel, "messages": messages.map { $0.json() },
                                               "max_tokens": maxTokens ?? cfg.maxTokens, "stream": true]
                    if !tools.isEmpty { body["tools"] = tools.map { $0.json() } }
                    if let t = temperature { body["temperature"] = t }
                    req.httpBody = try JSONSerialization.data(withJSONObject: body)

                    // tool_calls 在 SSE 里是分片下发的：按 index 累积 id / name / arguments。
                    // 有的网关只在第一片带 id/name、后面只给 arguments 增量；也有的反过来。
                    // 所以三样都按"非空才覆盖 / 追加"处理，最后再按 index 排序补齐缺省值，
                    // 这样模型写的多工具并行调用也不会被拼错参数。
                    var calls: [Int: (id: String, name: String, args: String)] = [:]

                    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                    if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        var msg = ""
                        for try await line in bytes.lines { msg += line }
                        throw AIError.http(http.statusCode, String(msg.prefix(200)))
                    }
                    for try await rawLine in bytes.lines {
                        if Task.isCancelled { break }
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let data = payload.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                        if let u = json["usage"] as? [String: Any],
                           let total = u["total_tokens"] as? Int, total > 0 {
                            continuation.yield(.usage(total))
                            continue
                        }
                        guard let choices = json["choices"] as? [[String: Any]],
                              let first = choices.first,
                              let delta = first["delta"] as? [String: Any] else { continue }
                        if let rc = delta["reasoning_content"] as? String, !rc.isEmpty {
                            continuation.yield(.thinking(rc))
                        }
                        if let ct = delta["content"] as? String, !ct.isEmpty {
                            continuation.yield(.text(ct))
                        }
                        if let tc = delta["tool_calls"] as? [[String: Any]] {
                            for c in tc {
                                let idx = c["index"] as? Int ?? 0
                                var cur = calls[idx] ?? ("", "", "")
                                if let id = c["id"] as? String, !id.isEmpty { cur.id = id }
                                if let fn = c["function"] as? [String: Any] {
                                    if let n = fn["name"] as? String, !n.isEmpty { cur.name = n }
                                    if let a = fn["arguments"] as? String { cur.args += a }
                                }
                                calls[idx] = cur
                            }
                        }
                    }
                    let final = calls.keys.sorted().compactMap { i -> AIToolCall? in
                        guard let c = calls[i], !c.name.isEmpty else { return nil }
                        return AIToolCall(id: c.id.isEmpty ? "call_\(i)" : c.id,
                                          name: c.name,
                                          arguments: c.args.isEmpty ? "{}" : c.args)
                    }
                    if !final.isEmpty { continuation.yield(.toolCalls(final)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func fetchModels() async throws -> [String] {
        let cfg = loadConfig()
        if cfg.apiKey.isEmpty { throw AIError.notConfigured }
        guard let url = URL(string: "\(normalized(cfg.baseURL))/models") else { throw AIError.invalidURL }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        if !cfg.sessionID.isEmpty { req.setValue(cfg.sessionID, forHTTPHeaderField: "X-Hermes-Session-Id") }
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]] else { return [] }
        return list.compactMap { $0["id"] as? String }.sorted()
    }

    static func testConnection() async -> String {
        do {
            let r = try await chat(system: "", user: "回复两个字：可用", maxTokens: 800)
            return "✅ 连接成功 · 模型 \(r.model) · 耗时 \(String(format: "%.1f", r.duration))s · tokens \(r.totalTokens)"
        } catch {
            return "❌ \(error.localizedDescription)"
        }
    }
}

// MARK: - 旧接口兼容：system + user 简版（其他页面仍在用）

extension AIClient {
    static func stream(system: String, user: String, model: String? = nil,
                       maxTokens: Int? = nil, temperature: Double? = nil) -> AsyncThrowingStream<AIStreamChunk, Error> {
        var msgs: [AIChatMsg] = []
        if !system.isEmpty { msgs.append(AIChatMsg(role: .system, content: system)) }
        msgs.append(AIChatMsg(role: .user, content: user))
        return streamMessages(msgs, model: model, maxTokens: maxTokens, temperature: temperature)
    }
}

// MARK: - 上下文组装：把工作台数据变成模型能读的文本

enum AIContext {
    static func projects(_ ps: [Project]) -> String {
        ps.map { p in
            "- \(p.name)｜状态：\(p.status)｜负责人：\(p.owner.isEmpty ? "未指派" : p.owner)｜进度：\(p.progress)%｜周期：\(p.startDate)~\(p.dueDate)" + (p.risk.isEmpty ? "" : "｜风险：\(p.risk)")
        }.joined(separator: "\n")
    }

    static func tasks(_ ts: [TaskItem]) -> String {
        ts.map { t in
            "- [\(t.status)] \(t.title)｜优先级：\(t.priority)｜执行人：\(t.assignee.isEmpty ? "未指派" : t.assignee)｜截止：\(t.dueDate.isEmpty ? "无" : t.dueDate)"
        }.joined(separator: "\n")
    }

    static func members(_ ms: [Member]) -> String {
        ms.map { m in
            "- \(m.name)｜\(m.role)｜状态：\(m.status)｜负载：\(m.load)%" + (m.note.isEmpty ? "" : "｜备注：\(m.note)")
        }.joined(separator: "\n")
    }

    static func events(_ es: [EventItem]) -> String {
        es.map { e in "- \(e.startAt)~\(e.endAt) \(e.title)（\(e.type)\(e.place.isEmpty ? "" : "@" + e.place)）" }.joined(separator: "\n")
    }

    static func reports(_ rs: [ReportItem], store: Store) -> String {
        rs.map { r in
            let who = store.members.first { $0.id == r.memberId }?.name ?? "未指派"
            return "### \(who) · \(r.kind) · \(r.reportDate)\n标题：\(r.title)\n内容：\(r.content)"
        }.joined(separator: "\n\n")
    }

    static func commits(_ cs: [GitCommit], repo: String, branch: String) -> String {
        "仓库：\(repo) 分支：\(branch)\n" + cs.prefix(30).map { c in
            "- \(c.shortSha) \(c.author) \(c.date) \(c.headline)"
        }.joined(separator: "\n")
    }
}
