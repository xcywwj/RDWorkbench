// MARK: - Swift 版 Agent 内核
//
// 这一层对标 hermes 的 agent 内核，但我们只实现「自己用得到的部分」：
// - 工具调用闭环（function calling）：模型要工具 → 系统执行 → 结果回传 → 模型继续
// - 工具注册表：从「能力清单」自动生成 JSON Schema，新增能力只改清单，不改提示词
// - 安全分层：只读工具自动执行，写入工具一律生成确认卡（模型永远碰不到直接落库）
// - 无工具能力时自动回退到「文本动作块」解析，保证旧模型/网关也能用
//
// 未移植的部分（hermes 有但我们要不起或用不上）：多通道 gateway、社区技能市场、
// 多 agent 编排。通道层（飞书）将来单独实现，不进这个内核。

import Foundation
import SwiftUI

@MainActor
final class AgentEngine {

    // MARK: 回调：把内核的进展实时反映到界面上

    struct Hooks {
        /// 思考过程增量（推理模型的 reasoning_content）
        var onThinking: (String) -> Void = { _ in }
        /// 正文增量
        var onText: (String) -> Void = { _ in }
        /// 工具开始执行（工具名、给人类看的摘要）
        var onToolStart: (String, String) -> Void = { _, _ in }
        /// 工具执行完成（动作、回执首行）
        var onToolDone: (ChiefAction, String) -> Void = { _, _ in }
        /// 写入类动作：不落库，交给界面渲染确认卡
        var onConfirm: (ChiefAction) -> Void = { _ in }
        /// 选项卡：信息不足时让用户点选
        var onOptions: (String, [String]) -> Void = { _, _ in }
        /// 状态行（进度提示）
        var onStatus: (String) -> Void = { _ in }
    }

    struct Outcome {
        var text = ""
        var trace: [String] = []
        var rounds = 0
        var askedUser = false
        var pendingConfirm: [ChiefAction] = []
        var usedFallback = false
        /// 本轮（含工具回喂的每一轮）模型报的 token 合计，用于 ai_runs 留痕
        var tokens = 0
    }

    let store: Store
    private let hooks: Hooks

    init(store: Store, hooks: Hooks) {
        self.store = store
        self.hooks = hooks
    }

    // MARK: - 工具注册表

    /// 只读、可自动执行的工具（唯一事实来源在 StewardTools.catalog，这里只是给内核用的视图）
    static let autoToolDefs = StewardTools.autoToolDefs

    static var autoToolNames: Set<String> { Set(autoToolDefs.map { $0.name }) }
    static var confirmToolNames: Set<String> { Set(ChiefContext.ChiefCapabilities.all.map { $0.action }) }

    /// 交给模型的工具列表：自动动作（catalog 的 auto）＋ 写操作能力清单 ＋ 本机action（终端/Python/写文件，必须确认）
    static func toolSpecs() -> [AIToolSpec] {
        var out: [AIToolSpec] = []
        for d in autoToolDefs {
            out.append(AIToolSpec(name: d.name, description: d.desc, parameters: schema(d.fields)))
        }
        for d in StewardTools.confirmLocalToolDefs {
            out.append(AIToolSpec(name: d.name, description: d.desc + "（本机能力，需用户在确认卡上点执行）",
                                  parameters: schema(d.fields)))
        }
        for c in ChiefContext.ChiefCapabilities.all {
            var desc = "\(c.entity)：\(c.purpose)。需要用户在确认卡上点「执行」才生效"
            if !c.cautions.isEmpty { desc += "。注意：" + c.cautions.joined(separator: "；") }
            out.append(AIToolSpec(name: c.action, description: desc, parameters: schema(c.fields)))
        }
        return out
    }

    private static func schema(_ fields: [ChiefContext.ChiefCapabilities.Field]) -> [String: Any] {
        var props: [String: Any] = [:]
        for f in fields {
            props[f.key] = ["type": "string",
                            "description": f.note.isEmpty ? f.label : "\(f.label)（\(f.note)）"]
        }
        return ["type": "object",
                "properties": props,
                "required": fields.filter { $0.required }.map { $0.key }] as [String: Any]
    }

    // MARK: - 能力探测（结果缓存，避免每次对话都多发一次请求）

    private static var cachedToolsOK: Bool?

    static func toolsAvailable() async -> Bool {
        if let c = cachedToolsOK { return c }
        let ok = await AIClient.supportsTools()
        cachedToolsOK = ok
        return ok
    }

    // MARK: - 主循环

    /// 一个用户请求最多跑 4 轮：1 轮「理解 + 可能要工具」，之后每次工具结果回喂算一轮。
    /// 上限是防死循环的保险丝——模型偶尔会反复要同一个工具，到顶就让它按已有信息收尾。
    ///
    /// toolsEnabled：网关/模型支持结构化工具调用时才走 function calling。
    /// 不支持时仍然走这个循环——只是流式请求不带 tools，模型会输出「文本动作块」，
    /// 由下面的回退解析接手。这样首页对话 / 飞书通道只需要一条执行路径。
    func run(system: String, userText: String, history: [AIChatMsg],
             model: String?, maxRounds: Int = 4, toolsEnabled: Bool = true) async -> Outcome {
        // 注入实时数据快照（项目/任务/成员/邮件/服务器/记忆等）。
        // 工具闭环的调用方（首页聊天、飞书通道）只传了裸提示词，不注入的话模型看不到
        // 项目列表等项目名，就会出现「工作站」对不上「工作台」还硬建任务的失忆问题。
        let sys = system + "\n\n【工作台实时数据】\n" + ChiefContext.build(store: store, query: userText)
        var messages: [AIChatMsg] = [AIChatMsg(role: .system, content: sys)]
        messages.append(contentsOf: history)
        messages.append(AIChatMsg(role: .user, content: userText))

        var out = Outcome()

        for round in 1...maxRounds {
            out.rounds = round
            var text = ""
            var calls: [AIToolCall] = []

            do {
                for try await ev in streamEvents(messages: messages, model: model, toolsEnabled: toolsEnabled) {
                    if Task.isCancelled { break }
                    switch ev {
                    case .thinking(let t):
                        hooks.onThinking(t)
                    case .text(let d):
                        text += d
                        hooks.onText(d)
                    case .toolCalls(let c):
                        calls = c
                    case .usage(let n):
                        out.tokens += n
                    }
                }
            } catch {
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                out.text = "❌ " + msg
                hooks.onStatus("❌ " + msg)
                return out
            }
            if Task.isCancelled { return out }

            // 模型没走工具协议：回退到旧式文本动作块解析。
            // 保留这条路是因为网关关闭工具能力时模型只会「说」动作块，
            // 回退后仍然只有只读动作会自动执行，写入动作照样进确认卡，安全边界不变。
            if calls.isEmpty {
                let (clean, actions) = ChiefActionParser.extract(from: text)
                if actions.isEmpty {
                    out.text = clean
                    return out
                }
                out.usedFallback = true
                let (done, cont) = await handleFallbackActions(actions, into: &messages)
                out.askedUser = done.askedUser
                out.pendingConfirm = done.pendingConfirm
                out.trace.append(contentsOf: done.trace)
                if !cont { out.text = clean; return out }
                continue
            }

            // 本轮结束：把 assistant（含 tool_calls）并入消息
            messages.append(AIChatMsg(role: .assistant, content: text, toolCalls: calls))

            var stop = false
            var asked = false
            for call in calls {
                let action = ChiefAction(kind: call.name, args: call.args())
                let result = await execute(action)

                switch result.kind {
                case .auto:
                    messages.append(AIChatMsg(role: .tool, content: result.text,
                                              toolCallID: call.id, name: call.name))
                    let line = result.text.split(separator: "\n").first.map(String.init) ?? "✅ 已执行"
                    out.trace.append(line)
                    if action.kind != "ask_user" { hooks.onToolDone(action, line) }
                case .confirm:
                    out.pendingConfirm.append(action)
                    hooks.onConfirm(action)
                    messages.append(AIChatMsg(role: .tool,
                                              content: "已生成确认卡，等用户在卡片上点「执行」后生效。",
                                              toolCallID: call.id, name: call.name))
                    stop = true
                case .asked:
                    asked = true
                    messages.append(AIChatMsg(role: .tool, content: result.text,
                                              toolCallID: call.id, name: call.name))
                case .unknown:
                    messages.append(AIChatMsg(role: .tool, content: result.text,
                                              toolCallID: call.id, name: call.name))
                }
            }
            if asked { out.askedUser = true; out.text = text; return out }
            if stop { out.text = text; return out }
            if Task.isCancelled { return out }
        }

        out.text = "（已到最大轮次，下面按已有信息给结论）"
        return out
    }

    // MARK: - 一轮请求（带/不带工具协议）

    /// 统一成 AIStreamEvent 的流：支持工具时走 streamTurn（会带 tool_calls），
    /// 不支持时走普通流式，只映射 thinking/text/usage。没工具能力的网关会直接把
    /// `tools` 字段拒掉，所以这两种请求必须分开，不能靠「模型不回工具调用」来兜。
    private func streamEvents(messages: [AIChatMsg], model: String?, toolsEnabled: Bool) -> AsyncThrowingStream<AIStreamEvent, Error> {
        guard toolsEnabled else {
            return AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await chunk in AIClient.streamMessages(messages, model: model, maxTokens: nil) {
                            if Task.isCancelled { break }
                            switch chunk {
                            case .thinking(let t): continuation.yield(.thinking(t))
                            case .text(let t): continuation.yield(.text(t))
                            case .usage(let n): continuation.yield(.usage(n))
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
        return AIClient.streamTurn(messages: messages, tools: Self.toolSpecs(), model: model)
    }

    // MARK: 工具执行

    private enum ExecKind { case auto, confirm, asked, unknown }

    private func execute(_ a: ChiefAction) async -> (kind: ExecKind, text: String) {
        if a.kind == "ask_user" {
            let q = (a.args["question"] ?? "").trimmingCharacters(in: .whitespaces)
            let opts = (a.args["options"] ?? "")
                .split(whereSeparator: { ",，、;；/|\n".contains($0) })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .prefix(6)
                .map { String($0) }
            hooks.onOptions(q.isEmpty ? "需要你确认一下：" : q, opts)
            return (.asked, "已向用户展示选项卡（\(opts.joined(separator: " / "))），等待选择，本轮到此为止。")
        }

        // 本机能力（终端 / Python / 文件 / 网页）：总开关没开就把原因回给模型，别让它反复试。
        // 只读类（read_file / list_dir / fetch_url）自动执行并留审计；
        // 有副作用类（run_command / run_python / write_file）一律走确认卡，飞书即使开了「自动执行」也不放行这一类。
        if StewardTools.isLocal(a.kind) {
            guard LocalExec.isEnabled else {
                return (.auto, "❌ 本地能力未开启：提醒用户到「设置 → 本地 AI 能力」打开总开关后再试")
            }
            if StewardTools.isAuto(a.kind) {
                hooks.onToolStart(a.kind, a.summary)
                hooks.onStatus("正在执行：" + a.summary)
                let r = await LocalExec.performAction(a, store: store, source: "chat")
                return (.auto, r)
            }
            return (.confirm, "待用户确认（本机动作需要确认）")
        }

        if Self.autoToolNames.contains(a.kind) {
            hooks.onToolStart(a.kind, a.summary)
            hooks.onStatus("正在执行：" + a.summary)
            let r: String
            if a.kind == "run_skill" {
                r = await runSkill(a)
            } else {
                r = await ChiefSkills.perform(a, store: store)
            }
            return (.auto, r)
        }

        // 写入类动作到这里就停：只回一句"待用户确认"，由界面渲染确认卡。
        // 这是有意为之的安全闸——模型可能被对话内容诱导直接落库，最终执行必须经过人。
        if Self.confirmToolNames.contains(a.kind) {
            return (.confirm, "待用户确认")
        }

        return (.unknown, "❌ 未知工具「\(a.kind)」，请改用能力清单里的工具")
    }

    private func runSkill(_ a: ChiefAction) async -> String {
        let key = (a.args["skill"] ?? "").trimmingCharacters(in: .whitespaces)
        let pool = store.stewardSkills.filter { $0.enabled == 1 }
        guard !key.isEmpty else {
            return "❌ 缺少技能名，现有技能：" + (pool.isEmpty ? "（技能库是空的）" : pool.map { "《\($0.name)》" }.joined(separator: "、"))
        }
        let matched = pool.first { $0.name == key || $0.slug == key }
            ?? pool.first { $0.name.contains(key) || key.contains($0.name) }
        guard let skill = matched else {
            return "❌ 没找到技能「\(key)」，现有：" + pool.map { "《\($0.name)》" }.joined(separator: "、")
        }
        let input = (a.args["input"] ?? "").trimmingCharacters(in: .whitespaces)
        let out = await SkillRunner.run(skill, input: input, store: store) { step in
            self.hooks.onStatus(step)
        }
        var text = out.ok ? out.text : "（技能跑完没有产生结论，可补充具体要求后重试）"
        if !out.trace.isEmpty {
            text += "\n\n---\n**执行轨迹**\n" + out.trace.map { "- " + $0 }.joined(separator: "\n")
        }
        return "✅ 技能《\(skill.name)》执行完成：\n\n" + text
    }

    // MARK: 回退路径（模型没用工具协议，仍输出文本动作块）

    /// 返回 (本轮产出, 是否继续下一轮)
    private func handleFallbackActions(_ actions: [ChiefAction],
                                       into messages: inout [AIChatMsg]) async -> (Outcome, Bool) {
        var out = Outcome()
        var results: [String] = []

        for a in actions {
            if a.isAuto {
                if a.kind == "ask_user" {
                    let r = await execute(a)
                    out.askedUser = true
                    results.append("### \(a.label)\n" + r.text)
                    continue
                }
                hooks.onToolStart(a.kind, a.summary)
                hooks.onStatus("正在执行：" + a.summary)
                let r: String
                if StewardTools.isLocal(a.kind) {
                    // 本机只读动作：走统一的执行+审计入口（source 记 chat，别记成 skill）
                    r = await LocalExec.performAction(a, store: store, source: "chat")
                } else if a.kind == "run_skill" {
                    r = await runSkill(a)
                } else {
                    r = await ChiefSkills.perform(a, store: store)
                }
                let line = r.split(separator: "\n").first.map(String.init) ?? "✅ 已执行"
                out.trace.append(line)
                hooks.onToolDone(a, line)
                results.append("### \(a.label)\n" + r)
            } else {
                out.pendingConfirm.append(a)
                hooks.onConfirm(a)
            }
        }
        if !results.isEmpty {
            messages.append(AIChatMsg(role: .user,
                                      content: "【工具执行结果】\n" + results.joined(separator: "\n\n")
                                        + "\n\n请基于以上结果继续完成任务。"))
        }
        if out.askedUser { return (out, false) }
        return (out, !results.isEmpty)
    }
}

// MARK: - 对话历史 → 模型消息

enum AgentHistory {
    /// 最近原文的字符预算（与服务端 ConversationCompactor 保持一致）
    static let historyCharBudget = 20_000
    /// 摘要最大长度
    static let summaryCharBudget = 3_000
    private static let summaryPrompt = """
        你是对话摘要器。把下面的历史对话压缩成要点，供后续继续对话使用。
        保留：用户目标与偏好、已确认的结论/决策、关键数据（人名/项目/时间/数字）、未完成待办；
        丢弃：寒暄、重复内容、思考过程、被推翻的中间方案；总长度不超过 \(summaryCharBudget) 字。
        """

    /// 只取最近预算内的原文；被挤出去的更早内容压成摘要（存 meta，按会话隔离）。
    /// 与服务端一致：压缩发生在组装请求之前，失败时沿用上一版摘要，不阻塞对话。
    static func build(from msgs: [ChiefMsg], sessionId: Int64? = nil) async -> [AIChatMsg] {
        let items: [(role: String, text: String)] = msgs.compactMap { m in
            let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return (m.role, text)
        }
        var start = items.count
        var chars = 0
        while start > 0 {
            let n = items[start - 1].text.count
            if chars + n > historyCharBudget { break }
            chars += n
            start -= 1
        }

        var out: [AIChatMsg] = []
        if start > 0, let sid = sessionId,
           let summary = await summaryFor(sessionId: sid, older: Array(items[0..<start])) {
            out.append(AIChatMsg(role: .system,
                                 content: "更早对话的压缩摘要（作为背景，不要原样复述）：\n" + summary))
        }
        for item in items[start...] {
            out.append(AIChatMsg(role: item.role == "user" ? .user : .assistant, content: item.text))
        }
        return out
    }

    /// 读取/更新本地摘要。用「已覆盖的消息条数」做增量判断；条数变化就重压一次。
    private static func summaryFor(sessionId: Int64,
                                   older: [(role: String, text: String)]) async -> String? {
        let summaryKey = "chat_summary_\(sessionId)"
        let countKey = "chat_summary_count_\(sessionId)"
        let stored = DB.shared.metaGet(summaryKey) ?? ""
        let covered = Int(DB.shared.metaGet(countKey) ?? "") ?? 0
        let fresh = older.count - covered
        guard fresh > 0 else { return stored.isEmpty ? nil : stored }

        let freshChars = older.suffix(fresh).reduce(0) { $0 + $1.text.count }
        guard fresh >= 6 || freshChars >= 2_000 else {
            return stored.isEmpty ? nil : stored
        }

        let joined = older.map { ($0.role == "user" ? "用户：" : "助手：") + $0.text }
            .joined(separator: "\n")
        let input = String(joined.suffix(12_000))
        do {
            let result = try await AIClient.chat(system: summaryPrompt, user: input, maxTokens: 900)
            let text = result.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return stored.isEmpty ? nil : stored }
            let capped = String(text.prefix(summaryCharBudget))
            DB.shared.metaSet(summaryKey, capped)
            DB.shared.metaSet(countKey, String(older.count))
            return capped
        } catch {
            return stored.isEmpty ? nil : stored
        }
    }
}
