import Foundation

// MARK: - 邮件 Agent 的提示词与执行器
//
// 职责：5 个邮件 Agent 的内置系统提示词，以及统一调用入口（模型选择 / 写 ai_runs 留痕 / 结果解析）。
// 位置：Service/Mail 层，依赖 AIClient 与 Store；UI 只调 MailAgentRunner.*，不直接拼提示词。
// 注意：
//   - 提示词是产品文案，改字会改变输出格式；compose 靠「主题：」行拆主题，改提示词要同步改解析；
//   - store.agent(slug:) 里用户自定义的提示词 / 模型优先，内置的只是兜底（老库没种子时也能跑）；
//   - 模型调用统一走 AgentRunner.chatCustom：邮件入口和「AI 助手」页用同一份 Agent 配置、
//     同一条 ai_runs 留痕规则（成功带真实 tokens/耗时，失败记「❌ 原因」）；
//   - mail-classify 的提示词只作为配置展示：实时归类走 MailRules 本地规则（零延迟零成本），
//     刻意不调模型，所以这条 slug 不产生 ai_runs —— 那是产品选择，不是漏接。

// MARK: - 邮件 Agent 的系统提示词（内置，可在 AI 助手页编辑）

enum MailPrompts {
    static let digest = """
    你是研发管理者的邮件摘要助理。输入是一批未读邮件（含账号、发件人、主题、时间、正文节选）。
    输出 Markdown 简报，结构固定：
    ## 今日邮件简报（日期）
    1. 「必须今天处理」：逐条列出，每条含发件人 + 事项 + 为什么急
    2. 「需要回复」：逐条列出，附一句建议回复要点
    3. 「可忽略」：批量通知/营销，合并成一行统计
    ## 建议动作
    最多 3 条，一句话一条。
    规则：只用输入里的信息，不编造；没有对应邮件就写「无」；全文不超过 300 字；中文输出。
    """

    static let classify = """
    你是邮件分类助手。把邮件归入四类之一：工作 / 通知 / 营销 / 告警。
    判定：告警＝异常、故障、失败、超时；营销＝促销、活动、退订类群发；通知＝账单、续费、发票、验证码、系统提醒；其余为工作。
    只输出一个词，不要解释。
    """

    static let compose = """
    你是邮件撰写助理，服务研发管理者。根据用户给的要点与语气，写一封可直接发送的中文邮件。
    输出格式固定：
    主题：<一句话主题>

    <正文，含称呼、要点分段、结尾礼貌语、署名占位「——（你的名字）」>
    规则：语气按用户选择（正式/简洁/友好/坚定）；要点未提供的信息用「【待补充】」占位，不编造数字与承诺；正文不超过 300 字。
    """

    static let sendAssist = """
    你是发送助理，帮管理者决定什么时候发、发出后怎么跟。
    输出 Markdown：
    1. 「最佳发送时间」：给出具体时间段并说明理由（对方是客户/同事/外部供应商分别考虑）
    2. 「风险提示」：措辞、附件、抄送方面的注意事项
    3. 「未回复跟进」：给一段 3 句以内的跟进话术
    规则：不编造对方日程；中文输出。
    """

    static let qa = """
    你是邮件问答助理。只能依据提供的邮件片段回答用户问题。
    规则：
    - 回答开头结论一句话，后附依据（邮件主题 + 日期）
    - 找不到相关邮件就明确说「邮件库里没有相关记录」，绝不猜测
    - 涉及金额、期限、承诺时必须原文引用
    - 中文输出，控制在 200 字内
    """
}

// MARK: - 邮件 Agent 运行器（复用 AgentRunner 的配置解析与留痕）

@MainActor
enum MailAgentRunner {

    /// 内置兜底提示词（与 SeedData 种进 agents 表的一致；用户改过就以库里的为准）
    static func builtinPrompt(slug: String) -> String {
        switch slug {
        case "mail-digest": return MailPrompts.digest
        case "mail-classify": return MailPrompts.classify
        case "mail-compose": return MailPrompts.compose
        case "mail-send-assist": return MailPrompts.sendAssist
        case "mail-qa": return MailPrompts.qa
        default: return MailPrompts.qa
        }
    }

    /// 「这个 slug 实际会用哪段系统提示词」：库里配置优先，没有就内置兜底
    static func systemPrompt(slug: String, store: Store) -> String {
        if let a = store.agent(slug: slug), !a.prompt.isEmpty { return a.prompt }
        return builtinPrompt(slug: slug)
    }

    static func model(slug: String, store: Store) -> String? {
        guard let a = store.agent(slug: slug), !a.model.isEmpty else { return nil }
        return a.model
    }

    /// 统一调用：走 AgentRunner.chatCustom（同一套 prompt/model/留痕），返回正文。
    /// - 模板：agents.template 生效（种子是 {{input}}，等价于原样传正文；用户改过模板则按模板套），
    ///   这样「邮件 Agent 的上下文与模板替换」和 AgentRunner 是同一套逻辑，不会两边跑偏；
    /// - 停用：Agent 存在且被关闭时抛 403 —— 尤其 mail-send-assist 默认关闭，任何页面都不能误触发；
    /// - 失败：由 chatCustom 写一条「❌ 原因」的运行记录后再抛出，调用方照常显示错误。
    static func run(slug: String, user: String, store: Store, maxTokens: Int = 2048) async throws -> String {
        var body = user
        if let a = store.agent(slug: slug) {
            body = AgentRunner.buildUserMessage(agent: a, context: "", input: user)
        }
        let res = try await AgentRunner.chatCustom(slug: slug, user: body,
                                                   fallbackSystem: builtinPrompt(slug: slug),
                                                   store: store, maxTokens: maxTokens)
        return res.content
    }

    // MARK: 各 Agent 的具体任务

    static func digest(store: Store) async throws -> String {
        let unread = store.mails.filter { $0.isRead == 0 && $0.folder == "收件箱" }
        guard !unread.isEmpty else { return "收件箱没有未读邮件，无需生成简报。" }
        // 每封只截 200 字、最多 30 封：未读很多时也不会把提示词灌爆（控制单轮 token）
        let body = unread.prefix(30).map { m in
            "- [\(store.accountName(m.accountId))] \(m.mailDate) 发件人：\(m.fromName.isEmpty ? m.fromAddr : m.fromName)｜主题：\(m.subject)｜分类：\(m.label)\n  节选：\(m.body.prefix(200))"
        }.joined(separator: "\n")
        let out = try await run(slug: "mail-digest", user: "以下是未读邮件：\n\n" + body, store: store, maxTokens: 2048)
        store.addMailLog(slug: "mail-digest", title: "生成今日简报（\(unread.count) 封未读）",
                         detail: String(out.prefix(160)))
        DB.shared.metaSet("mail_digest_last", DateUtil.today())
        return out
    }

    static func classifyUnlabeled(store: Store) async -> Int {
        var count = 0
        for m in store.mails where m.label.isEmpty {
            let label = MailRules.classify(subject: m.subject, from: m.fromAddr, body: m.body)
            store.setMailLabel(m.id, label)
            count += 1
        }
        store.addMailLog(slug: "mail-classify", title: "实时归类 \(count) 封新邮件",
                         detail: MailRules.labels.map { "\($0) \(MailStats.countByLabel(store, label: $0))" }.joined(separator: " · "))
        return count
    }

    static func compose(points: String, tone: String, to: String, store: Store) async throws -> (subject: String, body: String) {
        let user = "要点：\n\(points)\n\n语气：\(tone)\n收件人：\(to.isEmpty ? "（未定）" : to)"
        let out = try await run(slug: "mail-compose", user: user, store: store, maxTokens: 2048)
        var subject = ""
        var body = out
        if let r = out.range(of: "主题："), out[..<r.lowerBound].count < 20 {
            let after = out[r.upperBound...]
            if let nl = after.firstIndex(of: "\n") {
                subject = String(after[..<nl]).trimmingCharacters(in: .whitespaces)
                body = String(after[after.index(after: nl)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return (subject, body)
    }

    static func answer(question: String, store: Store) async throws -> String {
        // 关键词召回：按问题切词打分，取最相关 8 封
        let tokens = question.components(separatedBy: CharacterSet(charactersIn: " ，。、？?！!：:；;的了吗呢是我你他"))
            .filter { $0.count >= 2 }
        var scored: [(MailItem, Int)] = store.mails.map { m in
            let text = m.subject + m.body + m.fromName + m.fromAddr
            let score = tokens.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
            return (m, score)
        }
        scored.sort { $0.1 > $1.1 }
        let picked = scored.prefix(8).filter { $0.1 > 0 }.map { $0.0 }
        let pool = picked.isEmpty ? Array(store.mails.prefix(8)) : picked
        guard !pool.isEmpty else { return "邮件库里还没有邮件，先到「邮箱中心」导入。" }
        // 每封只取前 500 字正文（8 封 ≈ 4k 字）：整封灌进去会让 token 失控，也没必要
        let ctx = pool.map { m in
            "【\(m.subject)】\(m.mailDate) 发件人：\(m.fromName.isEmpty ? m.fromAddr : m.fromName) 分类：\(m.label)\n\(m.body.prefix(500))"
        }.joined(separator: "\n\n---\n\n")
        let out = try await run(slug: "mail-qa", user: "邮件片段：\n\(ctx)\n\n问题：\(question)", store: store, maxTokens: 2048)
        store.addMailLog(slug: "mail-qa", title: "问答：\(String(question.prefix(20)))", detail: String(out.prefix(160)))
        return out
    }

    static func sendAdvice(subject: String, to: String, body: String, store: Store) async throws -> String {
        let user = "收件人：\(to)\n主题：\(subject)\n正文：\n\(body)"
        let out = try await run(slug: "mail-send-assist", user: user, store: store, maxTokens: 1536)
        store.addMailLog(slug: "mail-send-assist", title: "发送建议：\(String(subject.prefix(20)))",
                         detail: String(out.prefix(160)))
        return out
    }
}
