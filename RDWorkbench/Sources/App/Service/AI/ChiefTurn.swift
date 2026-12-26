// 一轮「总管事对话」的公共管道：所有入口（工作台界面 / 飞书机器人 / 自检）都从这里走。
//
// 为什么要有这个文件：
//   模型循环本身在 AgentEngine，但「跑完之后该做什么」原来是首页对话与飞书通道各写了一遍
//   ——技能沉淀、运行留痕、长期记忆抽取、会话排序。两边一抄就必然漂移：飞书那条链路
//   长期没有记忆沉淀、没有技能沉淀、ai_runs 里也查不到，等于「换了个入口就变傻」。
//   现在收口到这一处，通道只负责自己的传输（消息落库格式、确认卡怎么发）。
//
// 分层：Service/AI 的「编排层」——上面是 AgentEngine（模型循环），下面是 Store（落库）。
// 维护注意：
//   · 确认类动作（写操作）不在这里执行——各通道的安全策略不同（界面要卡片、飞书可能自动执行），
//     管道只把 pendingConfirm 原样交回去，由通道决定「自动执行 / 发确认卡 / 等用户点」。
//   · 记忆抽取是后台小调用，必须失败静默；这里只用 Task 起，不 await 主流程。
//   · 技能沉淀会改写回复正文（去掉 workbench-skill 块），所以 Result.text 是清洗后的文本。

import Foundation

@MainActor
enum ChiefTurn {

    /// 对话来源渠道。飞书会话要单独标记，否则侧栏里分不清哪条是机器人通道进来的。
    enum Channel: String {
        case local
        case feishu

        var agentLabel: String {
            switch self {
            case .local: return "总管事"
            case .feishu: return "总管事（飞书）"
            }
        }
    }

    struct Result {
        /// 给用户看的正文（已去掉动作块/技能块）
        var text = ""
        /// 实际执行的轮次（工具回喂也算一轮）
        var rounds = 0
        var tokens = 0
        var duration: TimeInterval = 0
        /// 写入类动作：交给通道决定怎么确认
        var pendingConfirm: [ChiefAction] = []
        var askedUser = false
        var usedFallback = false
        /// 本轮自动沉淀进技能库的技能名（界面可以提示一句）
        var sedimentedSkills: [String] = []
    }

    /// 跑一轮对话。hooks 负责把流式进展透给界面（无界面通道传空实现即可）。
    static func run(
        userText: String,
        history: [AIChatMsg],
        store: Store,
        channel: Channel,
        model: String? = nil,
        hooks: AgentEngine.Hooks = AgentEngine.Hooks(),
        toolsEnabled: Bool? = nil,
        sessionId: Int64? = nil
    ) async -> Result {
        var result = Result()

        // 1) 系统提示词：以 Agent 配置为准，没配过就用内置默认（机制说明在 ChiefContext.defaultPrompt）
        let agent = store.agent(slug: "chief-steward")
        let system = (agent?.prompt.isEmpty == false) ? agent!.prompt : ChiefContext.defaultPrompt

        // 2) 网关是否支持结构化工具调用：探测结果有缓存，不会每次多打一次请求
        let tools: Bool
        if let toolsEnabled {
            tools = toolsEnabled
        } else {
            tools = await AgentEngine.toolsAvailable()
        }
        let engine = AgentEngine(store: store, hooks: hooks)
        let started = Date()
        let outcome = await engine.run(system: system, userText: userText, history: history,
                                       model: model, toolsEnabled: tools)
        result.duration = Date().timeIntervalSince(started)
        result.tokens = outcome.tokens
        result.rounds = outcome.rounds
        result.pendingConfirm = outcome.pendingConfirm
        result.askedUser = outcome.askedUser
        result.usedFallback = outcome.usedFallback

        // 3) 技能沉淀：模型在回复末尾用 workbench-skill 块声明可复用流程 → 落库并给出提示
        let (clean, skills) = StewardSkillParser.extract(from: outcome.text)
        for skill in skills {
            store.saveSkill(skill)
            result.sedimentedSkills.append(skill.name)
        }
        result.text = clean.trimmingCharacters(in: .whitespacesAndNewlines)

        // 4) 运行留痕：所有通道共用一张 ai_runs，会话里的提问/结论都能回查
        let modelName = model ?? AIClient.loadConfig().model
        store.addRun(AIRun(agentId: agent?.id ?? 0,
                           agentName: channel.agentLabel,
                           model: modelName,
                           input: String(userText.prefix(400)),
                           output: String(result.text.prefix(4000)),
                           tokens: result.tokens,
                           duration: result.duration))

        // 5) 会话排序：有新消息就置顶（飞书会话以前只改名不更新时间，列表里一直沉底）
        if let sessionId, sessionId > 0 {
            store.touchChatSession(sessionId)
        }

        // 6) 长期记忆：后台抽取，失败静默（不能因为记东西把主回答搞坏）
        if !result.text.isEmpty {
            let reply = result.text
            Task { await StewardMemoryEngine.extract(userText: userText, reply: reply, source: channel.rawValue, store: store) }
        }
        return result
    }
}
