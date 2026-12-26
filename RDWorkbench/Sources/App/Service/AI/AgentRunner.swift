// Agent 的执行器（服务层）：按 slug 取 Agent、套模板、调模型、留运行记录。
//
// 分层：Service/AI。原来挂在 UI/Features/Agents 里，被对话页、任务模板、技能执行共用，
// 挪到服务层是为了让「跑 Agent」不再依赖任何 SwiftUI 视图。
// 维护注意：
//   - 流式与非流式都走这里，改模板占位符（{{context}} / {{input}}）会同时影响所有入口；
//   - AIStreamOutcome 是给调用方接流式结果用的，字段别随便删；
//   - 写 ai_runs 只允许走本文件的 record / recordFailure：邮件、运维这些入口的 prompt 形态不同，
//     但「找 Agent → 用它的 prompt/model → 留痕」必须是同一套，否则又会出现「这个入口没记录」；
//   - 失败也要留痕（output 记「❌ 原因」），否则历史里只剩成功记录，排查时看不出问题在哪。

import Foundation

struct AIStreamOutcome {
    let content: String
    let tokens: Int
    let duration: TimeInterval
    let model: String
}

@MainActor
enum AgentRunner {

    // MARK: - 留痕（全工程 ai_runs 的唯一写入口）

    /// 成功运行留痕：tokens / 耗时 / 实际模型都取自这次调用，不估、不猜。
    /// - Parameter name: 没有 Agent 记录的系统流水线（如邮件值守）传人看的名字，缺省用 Agent 名。
    static func record(slug: String, store: Store, input: String, output: String,
                       tokens: Int, duration: TimeInterval, model: String,
                       name: String? = nil) {
        let agent = store.agent(slug: slug)
        store.addRun(AIRun(agentId: agent?.id ?? 0,
                           agentName: name ?? agent?.name ?? slug,
                           model: model,
                           input: String(input.prefix(600)),
                           output: output,
                           tokens: max(tokens, 0),
                           duration: max(duration, 0)))
    }

    /// 失败运行留痕：output 固定以「❌ 」开头，历史里一眼能看出「这次为什么没结果」。
    @discardableResult
    static func recordFailure(slug: String, store: Store, input: String, error: Error,
                              duration: TimeInterval, model: String, name: String? = nil) -> String {
        let text = "❌ \(error.localizedDescription)"
        record(slug: slug, store: store, input: input, output: text, tokens: 0,
               duration: duration, model: model, name: name)
        return text
    }

    // MARK: - 非流式运行

    /// 统一入口：按 slug 找到启用中的 Agent，套用模板，调用模型并留痕
    static func run(slug: String, context: String, input: String, store: Store,
                    maxTokens: Int? = nil) async throws -> AIResult {
        let agent = try resolve(slug, store: store)
        let user = buildUserMessage(agent: agent, context: context, input: input)
        let modelName = agent.model.isEmpty ? AIClient.loadConfig().model : agent.model
        let started = Date()
        do {
            let res = try await AIClient.chat(system: agent.prompt, user: user,
                                              model: agent.model.isEmpty ? nil : agent.model,
                                              maxTokens: maxTokens)
            record(slug: slug, store: store, input: user, output: res.content,
                   tokens: res.totalTokens, duration: res.duration, model: res.model)
            return res
        } catch {
            recordFailure(slug: slug, store: store, input: user, error: error,
                          duration: Date().timeIntervalSince(started), model: modelName)
            throw error
        }
    }

    /// 非流式「业务层自组装正文」调用：邮件 Agent、邮件值守这类入口自己拼上下文，
    /// 但 system prompt / model 仍然优先用 Agent 配置（没配置才用内置兜底），并统一留痕。
    ///
    /// 与 run 的区别只有两处，都是为了让「各入口看到同一份配置」：
    ///  1. {{context}}/{{input}} 由调用方套好（邮件/值守的正文不是「上下文 + 补充指令」两段结构）
    ///  2. Agent 记录不存在时不报 404（老库/系统流水线也能跑），用 fallbackSystem 兜底；
    ///     但 Agent 存在且被关闭时仍然抛 403 —— 停用状态不能被别的页面绕过。
    static func chatCustom(slug: String, user: String, fallbackSystem: String = "",
                           store: Store, maxTokens: Int? = nil,
                           record shouldRecord: Bool = true) async throws -> AIResult {
        let agent = store.agent(slug: slug)
        if let agent, agent.enabled != 1 {
            throw AIError.http(403, "Agent「\(agent.name)」已关闭，请先在「AI 助手 → \(moduleName(agent.module))」里打开")
        }
        let system = agent.flatMap { $0.prompt.isEmpty ? nil : $0.prompt } ?? fallbackSystem
        let model = agent.flatMap { $0.model.isEmpty ? nil : $0.model }
        let modelName = model ?? AIClient.loadConfig().model
        let started = Date()
        do {
            let res = try await AIClient.chat(system: system, user: user,
                                              model: model, maxTokens: maxTokens)
            if shouldRecord {
                record(slug: slug, store: store, input: user, output: res.content,
                       tokens: res.totalTokens, duration: res.duration, model: res.model)
            }
            return res
        } catch {
            if shouldRecord {
                recordFailure(slug: slug, store: store, input: user, error: error,
                              duration: Date().timeIntervalSince(started), model: modelName)
            }
            throw error
        }
    }

    /// 模板套用（幂等，流式与非流式共用）
    static func buildUserMessage(agent: AgentItem, context: String, input: String) -> String {
        let tmpl = agent.template.isEmpty ? "{{context}}\n\n{{input}}" : agent.template
        return tmpl
            .replacingOccurrences(of: "{{context}}", with: context)
            .replacingOccurrences(of: "{{input}}", with: input.isEmpty ? "（无补充）" : input)
    }

    /// 非流式场景下的 Agent 查找（含启用校验）
    static func resolve(_ slug: String, store: Store) throws -> AgentItem {
        guard let agent = store.agent(slug: slug) else {
            throw AIError.http(404, "未找到 Agent：\(slug)")
        }
        guard agent.enabled == 1 else {
            throw AIError.http(403, "Agent「\(agent.name)」已关闭，请先在列表里打开")
        }
        return agent
    }

    /// 模块显示名（错误提示里指向具体页面，避免用户到处找）
    private static func moduleName(_ module: String) -> String {
        switch module {
        case "mail": return "邮件"
        case "ops": return "运维"
        default: return "办公"
        }
    }

    // MARK: - 流式运行

    /// 流式运行：返回一个异步片段流，调用方可边收边渲染
    static func stream(slug: String, context: String, input: String,
                       store: Store, maxTokens: Int? = nil) throws -> (AgentItem, AsyncThrowingStream<AIStreamChunk, Error>) {
        let agent = try resolve(slug, store: store)
        let user = buildUserMessage(agent: agent, context: context, input: input)
        let s = AIClient.stream(system: agent.prompt, user: user,
                                model: agent.model.isEmpty ? nil : agent.model,
                                maxTokens: maxTokens)
        return (agent, s)
    }

    /// 流式运行（回调版）：每收到一段就回调一次完整正文，适合直接绑定 @State 文本
    /// - onText：累计后的完整正文（直接赋给显示用的 State 即可）
    /// - onThinking：推理模型的思考片段，仅用于「思考中」提示，不进入正文
    static func streamInto(slug: String, context: String, input: String, store: Store,
                           maxTokens: Int? = nil,
                           onThinking: ((String) -> Void)? = nil,
                           onText: @escaping (String) -> Void) async throws -> AIStreamOutcome {
        let agent = try resolve(slug, store: store)
        let user = buildUserMessage(agent: agent, context: context, input: input)
        return try await streamCustom(slug: slug, user: user, store: store,
                                      maxTokens: maxTokens,
                                      onThinking: onThinking, onText: onText)
    }

    /// 流式「业务层自组装正文」调用：运维 AI 这类入口自己拼采集数据，
    /// 但 system prompt / model / 留痕仍走同一套 Agent 配置（与 chatCustom 对称）。
    static func streamCustom(slug: String, user: String, store: Store,
                             fallbackSystem: String = "", maxTokens: Int? = nil,
                             onThinking: ((String) -> Void)? = nil,
                             onText: @escaping (String) -> Void) async throws -> AIStreamOutcome {
        let agent = store.agent(slug: slug)
        if let agent, agent.enabled != 1 {
            throw AIError.http(403, "Agent「\(agent.name)」已关闭，请先在列表里打开")
        }
        let system = agent.flatMap { $0.prompt.isEmpty ? nil : $0.prompt } ?? fallbackSystem
        let model = agent.flatMap { $0.model.isEmpty ? nil : $0.model }
        let modelName = model ?? AIClient.loadConfig().model
        let started = Date()
        var full = ""
        var tokens = 0
        do {
            for try await chunk in AIClient.stream(system: system, user: user,
                                                   model: model, maxTokens: maxTokens) {
                switch chunk {
                case .thinking(let t): onThinking?(t)
                case .text(let d): full += d; onText(full)
                case .usage(let v): tokens = v
                }
            }
        } catch {
            recordFailure(slug: slug, store: store, input: user, error: error,
                          duration: Date().timeIntervalSince(started), model: modelName)
            throw error
        }
        let outcome = AIStreamOutcome(content: full, tokens: tokens,
                                      duration: Date().timeIntervalSince(started), model: modelName)
        if full.isEmpty {
            if Task.isCancelled {
                // 用户点了「停止」：和「模型没产出」区分开，历史里能看出是人为中断
                record(slug: slug, store: store, input: user, output: "⏹ 已取消（未产出正文）",
                       tokens: tokens, duration: outcome.duration, model: modelName)
            } else {
                // 「调用成功但没正文」也要留痕：推理模型把 max_tokens 耗在思考上时就是这种表现
                recordFailure(slug: slug, store: store, input: user, error: AIError.emptyResponse,
                              duration: outcome.duration, model: modelName)
            }
        } else {
            record(slug: slug, store: store, input: user, output: full,
                   tokens: tokens, duration: outcome.duration, model: modelName)
        }
        return outcome
    }
}
