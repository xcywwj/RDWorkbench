import Foundation

// MARK: - 邮件值守（Mail Autopilot）流水线
//
// 职责：定时 / 手动把新邮件交给模型判断，低风险动作自动落库（可撤销），影响承诺的动作入待确认并推飞书。
// 位置：Service/Mail 业务编排层；依赖 AIClient / ChiefExecutor / FeishuService / Notifier，数据读写走 Store。
// 注意：动作档位由 AutopilotPolicy 硬编码，模型无权决定；游标与「解析失败也算处理过」是为了避免反复烧钱。
//
// 与统一执行器的关系：
//   - 模型调用走 AgentRunner.chatCustom（record: false）：prompt 用这里的内置 systemPrompt 兜底
//     （若以后在 SeedData 补一条 mail-autopilot Agent，就会自动用库里配置的提示词 / 模型）；
//   - 每轮结束写一条汇总 ai_runs（真实 tokens / 模型耗时 / 失败原因），而不是每封一条，
//     否则每 30 分钟一轮会把「运行历史」刷满；
//   - run 是并发安全的：进程内静态标记 + meta 里带 TTL 的锁，GUI 定时器 / 设置页 / 命令行撞车时只跑一轮。
//
// 目标（见 docs/邮件值守设计.md §5）：定时读新邮件 → 判断是否与项目/任务相关 →
// 低风险动作（建任务/补备注/存草稿）立即落库并记下撤销信息 → 影响承诺的动作入
// autopilot_items(awaiting) 并发飞书确认卡等本人拍板 → 标记邮件、推进游标、写 run 汇总。
//
// 边界（与 AutopilotModels.AutopilotPolicy 一致，模型无权决定档位）：
//   - 白名单外的动作直接丢弃，不执行、不追问
//   - 自动档失败（项目名歧义 / 找不到任务）→ 降级为待确认，绝不猜、不静默丢
//   - 只处理游标之后的新邮件：首次开启先锚定到当前 MAX(id)，不会把历史邮件灌给模型
//   - 卡片推送失败不静默丢：降级成系统通知（设置页可见）
//
// 为什么把「读候选邮件」写成 SQL 直查而不是复用 store.mails：
//   store.mails 是按 mail_date 全量排序的展示数组，取「id > 游标 + 未值守」还得全量过一遍；
//   这里直接走索引列 id 的顺序扫描，一轮只取 limit 封，语义也更贴合游标。

@MainActor
enum MailAutopilot {

    // MARK: - 配置（meta 表，随备份走）

    /// 值守总开关：缺省/空 = 开（老库升级上来默认生效，用户可在设置页关）
    static let enabledKey = "autopilot_enabled"
    /// 已值守到的邮件 id（只处理 id > 游标的新邮件）
    static let cursorKey = "autopilot_cursor"
    /// 一轮最多处理几封（防止模型费用失控）
    static let batchKey = "autopilot_batch"
    private static let defaultBatch = 8
    /// 单封邮件正文送模型的最大字数（再长就截断，控制单轮 token）
    private static let bodyLimit = 4000

    static func enabled(store: Store) -> Bool {
        (DB.shared.metaGet(enabledKey) ?? "1") != "0"
    }

    static func setEnabled(_ on: Bool, store: Store) {
        DB.shared.metaSet(enabledKey, on ? "1" : "0")
    }

    /// 一轮条数上限：meta 里的 autopilot_batch 是硬上限，调用方传的 limit 只能更小
    static func batchLimit() -> Int {
        let n = Int(DB.shared.metaGet(batchKey) ?? "") ?? defaultBatch
        return max(1, min(n, 30))
    }

    // MARK: - 系统提示词
    //
    // 输出契约必须写死在提示词里：只认白名单 kind、必填参数不给就整条作废、
    // 不编造工作台里不存在的项目/任务/成员名 —— 解析层会再按 AutopilotPolicy 校验一遍。

    static let systemPrompt = """
    你是「研发管理工作台」的邮件值守助手。每次给你**一封**新邮件和一份工作台现状，你要判断这封邮件是否与工作台里的项目 / 任务 / 成员相关；只要相关，就抽出要落地的行动项。

    只输出**一个 JSON 对象**，不要 Markdown 围栏、不要任何解释文字：
    {"relevant": true 或 false, "summary": "一句话判断（≤40字）", "actions": [{"kind": "动作名", "title": "人看的一句话标题", "args": {"参数": "值"}}]}

    允许的动作与参数（其它动作一律不许出现；缺必填参数的动作会被整条丢弃）：
    - create_task：建任务（低风险，系统会自动落库）。args：title（必填，任务标题）、projectName、assignee、priority（高/中/低）、dueDate（yyyy-MM-dd）、detail
    - append_task_detail：给已有任务补一句备注（自动落库）。args：task（必填，任务标题，尽量照抄「进行中任务」里的原文）、note（必填）
    - save_mail_draft：存一封回复草稿（只落本机草稿，不会发送）。args：subject（必填）、body（必填）、to（收件人，可空）
    - update_task：改任务字段（会发确认卡）。args：task（必填）、status / priority / dueDate / assignee / newTitle / detail（任选其一以上）
    - set_task_status：改任务状态（会发确认卡）。args：task（必填）、status（必填，取值：待办 / 进行中 / 待评审 / 延后处理 / 已完成 / 废弃任务）
    - create_meeting：建会议（会发确认卡）。args：title（必填）、meetDate（必填）、attendees
    - create_event：加日程（会发确认卡）。args：title（必填）、startAt（必填）、place
    - schedule_set：改定时任务（会发确认卡）。args：slug（必填）、enabled（开/关）、interval（分钟）

    规则（必须遵守）：
    1. 只有邮件里**明确要求**要做的事才产生动作。寒暄、通知、营销、验证码、账单、系统提醒 → relevant=false、actions=[]。
    2. 不编造：项目名 / 任务名 / 成员名只能从「工作台现状」里取。对不上就留空或照抄邮件原文，不要凭空造名字。
    3. 同一件事只出一个动作；一封邮件最多 5 个动作。没有动作时 actions=[]。
    4. 日期一律 yyyy-MM-dd；「今天」用工作台现状里给的日期推算，别自己猜。
    5. 拿不准要不要改承诺 / 排期的，用 update_task、set_task_status 这类确认档，不要塞进 create_task。
    6. summary 说清「这封邮件要什么」，一句话即可。
    """

    // MARK: - 流水线：run

    /// 值守在 ai_runs 里的 slug / 展示名（当前 agents 表没有这一行，留痕时用它标识来源）
    private static let agentSlug = "mail-autopilot"
    private static let displayName = "邮件值守"

    /// 进程内 + meta 的双层运行锁：
    /// GUI 定时器、设置页「立即值守」、命令行 `--autopilot-now` 可能同时触发，
    /// 没有锁时两轮会读到同一批候选邮件，自动档动作（建任务 / 存草稿）就会重复落库。
    /// meta 锁带 TTL：进程崩掉留下的锁最多挡 15 分钟，不会把值守永久卡死。
    private static var inProcessRunning = false
    private static let lockKey = "autopilot_lock"
    private static let lockTTL: TimeInterval = 15 * 60

    private static func acquireRunLock() -> Bool {
        guard !inProcessRunning else { return false }
        if let raw = DB.shared.metaGet(lockKey), let ts = Double(raw),
           ts > 0, Date().timeIntervalSince1970 - ts < lockTTL {
            return false
        }
        inProcessRunning = true
        DB.shared.metaSet(lockKey, String(Date().timeIntervalSince1970))
        return true
    }

    private static func releaseRunLock() {
        inProcessRunning = false
        DB.shared.metaSet(lockKey, "0")
    }

    /// 跑一轮值守。responder 仅自检/测试注入（返回模型原始输出），生产走 AgentRunner.chatCustom。
    /// 返回值是落库后的 run（含 id 与汇总），调用方（设置页/定时器/CLI）直接用。
    @discardableResult
    static func run(store: Store, trigger: String, limit: Int = 8,
                    responder: ((String, String) async throws -> String)? = nil) async -> AutopilotRun {

        var run = AutopilotRun(trigger: trigger, status: "running", startedAt: DateUtil.now())

        // 关掉值守就整轮跳过（不写 run 记录，否则每 30 分钟往库里塞一条噪音）
        guard enabled(store: store) else {
            run.status = "skipped"
            run.summary = "邮件值守未开启，本轮跳过"
            run.finishedAt = DateUtil.now()
            return run
        }

        // 上一轮还没结束：跳过并留一条记录（否则同一封邮件会被两轮同时处理、动作重复落库）
        guard acquireRunLock() else {
            run.status = "skipped"
            run.summary = "上一轮值守还没结束，本轮跳过（防止重复处理同一封邮件）"
            run.finishedAt = DateUtil.now()
            run.id = store.autopilotInsertRun(run)
            store.autopilotFinishRun(id: run.id, status: run.status, scanned: 0, applied: 0,
                                     awaiting: 0, failed: 0, summary: run.summary)
            store.reloadAutopilot()
            return run
        }
        defer { releaseRunLock() }

        // 先落一条 running 记录：设置在跑的时候能看到"正在值守"，异常退出也留痕
        run.id = store.autopilotInsertRun(run)

        /// 收尾：统一写状态 + 汇总（run 与 DB 一起更新，避免两处不一致）
        func finish(_ status: String, _ summary: String) {
            run.status = status
            run.summary = summary
            run.finishedAt = DateUtil.now()
            store.autopilotFinishRun(id: run.id, status: status, scanned: run.scanned,
                                     applied: run.applied, awaiting: run.awaiting,
                                     failed: run.failed, summary: summary)
            store.reloadAutopilot()
        }

        // 游标为空 = 首次开启：先把游标锚定到当前最大邮件 id，历史邮件一封都不处理
        if (DB.shared.metaGet(cursorKey) ?? "").isEmpty {
            let maxId = maxMailID()
            DB.shared.metaSet(cursorKey, String(maxId))
            finish("ok", "首次开启，已锚定到邮件 #\(maxId)，从下一封新邮件开始值守")
            return run
        }
        var cursor = Int64(DB.shared.metaGet(cursorKey) ?? "") ?? 0

        // 取候选：收件箱里没值守过、且 id 在游标之后的新邮件
        let cap = max(1, min(limit, batchLimit()))
        let mails = candidateMails(after: cursor, limit: cap)
        guard !mails.isEmpty else {
            finish("ok", "没有待值守的新邮件")
            return run
        }

        let context = workspaceContext(store: store)
        var awaitings: [AutopilotItem] = []      // 本轮新入 awaiting 的动作（结尾推确认卡）
        var dropped = 0                          // 被白名单/参数校验/强信号丢掉的条数
        var failureNote = ""                     // 模型调用失败原因（写进汇总）
        // 本轮模型调用统计：结束时写一条汇总 ai_runs / 写进 run 汇总（按封记会把运行历史刷满）
        var aiCalls = 0
        var aiTokens = 0
        var aiDuration: TimeInterval = 0
        var aiModel = ""

        /// 调一次模型并把真实 tokens / 耗时累计下来。
        /// 邮件值守没有 Agent 种子行，用内置 systemPrompt 兜底；有 mail-autopilot 行时自动用库里的配置。
        func callModel(_ system: String, _ user: String) async throws -> String {
            let started = Date()
            let text: String
            if let responder {
                text = try await responder(system, user)
            } else {
                let res = try await AgentRunner.chatCustom(slug: Self.agentSlug, user: user,
                                                           fallbackSystem: system, store: store,
                                                           maxTokens: 1600, record: false)
                aiTokens += res.totalTokens
                aiModel = res.model
                text = res.content
            }
            aiDuration += Date().timeIntervalSince(started)
            aiCalls += 1
            return text
        }

        for mail in mails {
            run.scanned += 1
            let user = userPrompt(mail: mail, context: context)

            // 1) 调模型（真实链路或注入的 responder）
            let raw: String
            do {
                raw = try await callModel(systemPrompt, user)
            } catch {
                // 未配置 / 网络 / 限额：这封不标记、不推进游标，下轮重试；本轮停止，别空跑 8 次
                run.failed += 1
                failureNote = "模型调用失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                break
            }

            // 2) 解析：不是合法 JSON 就先追问一次「只输出 JSON」再解析（模型偶尔会加解释/围栏），
            //    仍失败才算处理失败：标记已处理并推进游标，否则每轮重试同一封、反复烧钱。
            var plan = parsePlan(raw)
            if plan == nil {
                let retryUser = user + "\n\n【更正】你上一次的输出不是合法 JSON。请直接输出一个 JSON 对象（以 { 开头、} 结尾），不要解释、不要 Markdown 围栏。"
                if let retryRaw = try? await callModel(systemPrompt, retryUser) {
                    plan = parsePlan(retryRaw)
                }
            }
            guard let plan else {
                run.failed += 1
                failureNote = "模型输出无法解析为 JSON（已重试 1 次仍是文本）"
                markProcessed(mail.id, store: store)
                cursor = mail.id
                continue
            }

            // 3) 不相关 / 没有动作：只标记邮件，不产生条目
            if !plan.relevant || plan.actions.isEmpty {
                markProcessed(mail.id, store: store)
                cursor = mail.id
                continue
            }

            // 4) 邮件里带「仅供参考 / 无需处理」这类强信号时，确认档动作不给按钮
            //    （避免模型把一封 FYI 邮件变成一堆要本人拍的确认卡）
            let suppressConfirm = AutopilotPolicy.shouldSuppressConfirm(text: mail.subject + mail.body)
            var accepted: [AutopilotAction] = []
            for a in plan.actions {
                guard AutopilotPolicy.isSupported(a.kind) else { dropped += 1; continue }
                if suppressConfirm, AutopilotPolicy.tier(for: a.kind) == "confirm" {
                    dropped += 1
                    continue
                }
                accepted.append(a)
            }
            // 5) 逐条执行 / 入待确认
            for a in accepted {
                guard let tier = AutopilotPolicy.tier(for: a.kind) else { dropped += 1; continue }
                if tier == "auto" {
                    let outcome = applyAuto(a, store: store)
                    let item = makeItem(mail: mail, runId: run.id, action: a, tier: "auto",
                                        status: outcome.ok ? "applied" : "awaiting",
                                        receipt: outcome.receipt, undo: outcome.ok ? outcome.undo : "")
                    let itemId = insertItem(item, store: store)
                    if outcome.ok {
                        run.applied += 1
                    } else {
                        // 自动档失败（项目名歧义 / 找不到任务）→ 降级为待确认，不静默丢
                        run.awaiting += 1
                        var pending = item
                        pending.id = itemId
                        awaitings.append(pending)
                    }
                } else {
                    let item = makeItem(mail: mail, runId: run.id, action: a, tier: "confirm",
                                        status: "awaiting")
                    let itemId = store.autopilotInsertItem(item)
                    run.awaiting += 1
                    var pending = item
                    pending.id = itemId
                    awaitings.append(pending)
                }
            }

            // 6) 标记邮件 + 推进游标（游标只在真正处理完一封后前进，失败的那封留给下轮）
            markProcessed(mail.id, store: store)
            cursor = mail.id
        }

        // 7) 结尾推确认卡：有待确认、非自检、否则降级系统通知
        var pushNote = ""
        if !awaitings.isEmpty, trigger != "smoke" {
            pushNote = await pushAwaiting(awaitings)
        }

        // 8) 写 run 汇总（成功 / 部分 / 失败）
        var status = "ok"
        if run.failed > 0 {
            status = (run.applied + run.awaiting > 0) ? "partial" : "failed"
        }
        var parts: [String] = []
        if run.scanned == 0 {
            parts.append("没有待值守的新邮件")
        } else {
            parts.append(run.oneLine)
        }
        if dropped > 0 { parts.append("丢弃 \(dropped) 条不合规动作") }
        if !failureNote.isEmpty { parts.append(failureNote) }
        if !pushNote.isEmpty { parts.append(pushNote) }
        if aiCalls > 0 {
            parts.append("模型 \(aiCalls) 次调用"
                         + (aiTokens > 0 ? " · tokens \(aiTokens)" : " · tokens 未回传")
                         + " · 耗时 \(String(format: "%.1f", aiDuration))s")
        }
        finish(status, parts.joined(separator: " · "))

        // 9) 运行留痕：一轮一条 ai_runs（真实 tokens / 模型耗时 / 失败原因），
        //    设置页记录与「AI 助手 → 运行历史」都能看到这轮值守花了多少。
        //    自检不写，避免给真实库塞噪音。
        if trigger != "smoke", aiCalls > 0 {
            AgentRunner.record(slug: Self.agentSlug, store: store,
                               input: "邮件值守一轮 · 触发 \(trigger) · 扫描 \(run.scanned) 封",
                               output: run.summary.isEmpty ? run.oneLine : run.summary,
                               tokens: aiTokens, duration: aiDuration,
                               model: aiModel.isEmpty ? AIClient.loadConfig().model : aiModel,
                               name: Self.displayName)
        }
        return run
    }

    // MARK: - 候选邮件 / 上下文

    /// 一封候选邮件（SQL 直查出来的最小字段集）
    private struct CandidateMail {
        var id: Int64 = 0
        var subject = ""
        var fromName = ""
        var fromAddr = ""
        var body = ""
        var mailDate = ""

        var fromLabel: String {
            if fromName.isEmpty { return fromAddr }
            if fromAddr.isEmpty { return fromName }
            return "\(fromName) <\(fromAddr)>"
        }
    }

    private static func maxMailID() -> Int64 {
        Int64(DB.shared.query("SELECT COALESCE(MAX(id),0) AS m FROM mails").first?["m"] ?? "0") ?? 0
    }

    private static func candidateMails(after cursor: Int64, limit: Int) -> [CandidateMail] {
        // folder 用「收件箱」字面量：mails 表没有 folder 索引，可用的过滤只有 id 上界，
        // 所以这里靠 id 顺序扫描 + LIMIT，单轮最多 limit 条，代价可控。
        let rows = DB.shared.query("""
            SELECT id, subject, from_name, from_addr, body, mail_date
            FROM mails
            WHERE folder='收件箱' AND (autopilot_at IS NULL OR autopilot_at='') AND id > ?
            ORDER BY id
            LIMIT ?
            """, [cursor, limit])
        return rows.map { r in
            CandidateMail(id: Int64(r["id"] ?? "0") ?? 0,
                          subject: r["subject"] ?? "",
                          fromName: r["from_name"] ?? "",
                          fromAddr: r["from_addr"] ?? "",
                          body: r["body"] ?? "",
                          mailDate: r["mail_date"] ?? "")
        }
    }

    /// 工作台现状：现有项目 / 进行中任务 / 成员名
    /// 给模型是为了让它「只说工作台里真实存在的名字」，解析不了就降级而不是硬猜。
    private static func workspaceContext(store: Store) -> String {
        var lines: [String] = []
        let projects = store.projects.prefix(20).map { $0.name }
        lines.append("现有项目：" + (projects.isEmpty ? "（无）" : projects.joined(separator: "、")))
        let openTasks = store.tasks.filter { TaskStatus.open.contains($0.status) }.prefix(30)
        let taskText = openTasks.map { t in
            t.assignee.isEmpty ? "《\(t.title)》" : "《\(t.title)》(\(t.assignee))"
        }.joined(separator: "、")
        lines.append("进行中任务：" + (taskText.isEmpty ? "（无）" : taskText))
        let members = store.members.prefix(30).map { $0.name }
        lines.append("成员：" + (members.isEmpty ? "（无）" : members.joined(separator: "、")))
        lines.append("今天：\(DateUtil.today())")
        return lines.joined(separator: "\n")
    }

    private static func userPrompt(mail: CandidateMail, context: String) -> String {
        let body = mail.body.count > bodyLimit ? String(mail.body.prefix(bodyLimit)) + "…（正文已截断）" : mail.body
        return """
        工作台现状（项目 / 任务 / 成员只能从这里取，不要编造）：
        \(context)

        === 待判断邮件 ===
        主题：\(mail.subject)
        发件人：\(mail.fromLabel)
        时间：\(mail.mailDate)
        正文：
        \(body)
        """
    }

    // MARK: - 解析：模型输出 → AutopilotPlan

    /// 容错解析：剥 ```json 围栏 → 取首个 { 到末个 } → JSONSerialization；
    /// 每个动作再按 AutopilotPolicy 校验白名单与必填参数，不合格的整条丢弃。
    /// 纯函数（不碰 DB / 网络），自检直接断言。
    static func parsePlan(_ raw: String) -> AutopilotPlan? {
        guard let text = jsonObjectText(raw), let data = text.data(using: .utf8) else { return nil }
        var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if obj == nil {
            // 兜底修复模型常见的小毛病：尾逗号、中文标点引号
            let repaired = text
                .replacingOccurrences(of: ",}", with: "}")
                .replacingOccurrences(of: ",]", with: "]")
                .replacingOccurrences(of: "，", with: ",")
            obj = repaired.data(using: .utf8)
                .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        }
        guard let obj else { return nil }

        var plan = AutopilotPlan()
        plan.summary = (obj["summary"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        // 动作先解析 + 校验，白名单外的直接丢（模型无权扩权）
        var actions: [AutopilotAction] = []
        if let list = obj["actions"] as? [[String: Any]] {
            for raw in list {
                let kind = (raw["kind"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !kind.isEmpty, AutopilotPolicy.isSupported(kind) else { continue }
                var args: [String: String] = [:]
                if let dict = raw["args"] as? [String: Any] {
                    for (k, v) in dict {
                        switch v {
                        case let s as String: args[k] = s
                        case let n as NSNumber: args[k] = n.stringValue
                        default: break
                        }
                    }
                }
                // 必填参数缺失 → 整条丢弃，不执行半截动作
                guard AutopilotPolicy.validate(kind: kind, args: args) == nil else { continue }
                let title = (raw["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                actions.append(AutopilotAction(kind: kind,
                                               title: title.isEmpty ? AutopilotPolicy.kindName(kind) : title,
                                               args: args))
            }
        }

        // relevant 缺省时按「有没有合法动作」推断，别让模型漏个字段就整封白扫
        if let flag = obj["relevant"] {
            plan.relevant = boolValue(flag)
        } else {
            plan.relevant = !actions.isEmpty
        }
        plan.actions = plan.relevant ? actions : []
        return plan
    }

    /// 取模型输出里的 JSON 主体：优先用 ``` 围栏内的内容，否则取首个 { 到末个 }
    private static func jsonObjectText(_ raw: String) -> String? {
        var s = raw.replacingOccurrences(of: "```json", with: "```")
            .replacingOccurrences(of: "```JSON", with: "```")
        if let open = s.range(of: "```") {
            let rest = s[open.upperBound...]
            if let close = rest.range(of: "```") {
                let inner = String(rest[..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !inner.isEmpty { s = inner }
            }
        }
        s = s.replacingOccurrences(of: "```", with: "")
        guard let start = s.firstIndex(of: "{"), let end = s.lastIndex(of: "}"), start < end else { return nil }
        return String(s[start...end])
    }

    private static func boolValue(_ v: Any) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        if let s = v as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return t == "true" || t == "1" || t == "yes" || t == "是"
        }
        return false
    }

    // MARK: - 自动档执行（可撤销、不对外、不承诺）

    /// 自动档执行结果：ok=false 时 receipt 以 ❓ 开头，调用方据此降级为 awaiting
    private struct AutoOutcome {
        var ok: Bool
        var receipt: String
        /// 撤销所需信息 JSON（create_task: taskId / append: taskId+prevDetail / draft: draftId）
        var undo: String = ""
    }

    private static func applyAuto(_ a: AutopilotAction, store: Store) -> AutoOutcome {
        switch a.kind {
        case "create_task": return autoCreateTask(a, store: store)
        case "append_task_detail": return autoAppendDetail(a, store: store)
        case "save_mail_draft": return autoSaveDraft(a, store: store)
        default: return AutoOutcome(ok: false, receipt: "❓ 不支持的动作：\(a.kind)")
        }
    }

    // 建任务：项目名必须能唯一解析才落项目，解析不了就降级待确认（不猜项目）
    private static func autoCreateTask(_ a: AutopilotAction, store: Store) -> AutoOutcome {
        let title = (a.args["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return AutoOutcome(ok: false, receipt: "❓ 缺少任务标题，没建") }

        var t = TaskItem(title: title)
        t.detail = a.args["detail"] ?? ""

        let projectRaw = (a.args["projectName"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var projectNote = ""
        if !projectRaw.isEmpty {
            switch ChiefExecutor.resolveProjectName(projectRaw, store: store) {
            case .resolved(let pid, let name, _):
                t.projectId = pid
                projectNote = "（项目：\(name)）"
            case .ambiguous(let candidates):
                return AutoOutcome(ok: false,
                                   receipt: "❓ 项目「\(projectRaw)」有歧义（候选：\(candidates.joined(separator: " / "))），任务没建，等你确认")
            case .unresolvable:
                return AutoOutcome(ok: false,
                                   receipt: "❓ 项目「\(projectRaw)」在工作台里没对上，任务没建，等你确认")
            }
        }

        // 执行人：能对上成员就用成员实名，对不上也照原样落库（与 ChiefExecutor 口径一致）
        let assignee = (a.args["assignee"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !assignee.isEmpty {
            if let m = store.members.first(where: {
                $0.name == assignee || $0.name.contains(assignee) || assignee.contains($0.name)
            }) {
                t.assignee = m.name
            } else {
                t.assignee = assignee
            }
        }
        let priority = a.args["priority"] ?? ""
        t.priority = ["高", "中", "低"].contains(priority) ? priority : "中"
        if let st = a.args["status"], TaskStatus.all.contains(st) { t.status = st }
        t.dueDate = normalizedDate(a.args["dueDate"] ?? "")

        store.saveTask(t)
        // Store.saveTask 不返回 id：取同连接上的 last_insert_rowid，再用标题反查兜底，
        // 撤销必须拿到准确的 taskId。
        let taskId = lastTaskID(title: title)
        var tail = projectNote
        if !t.assignee.isEmpty { tail += "（执行人 \(t.assignee)）" }
        if !t.dueDate.isEmpty { tail += "（截止 \(t.dueDate)）" }
        let receipt = "✅ 已创建任务「\(title)」\(tail)"
        return AutoOutcome(ok: true, receipt: receipt,
                           undo: AutopilotItem.encodeArgs(["taskId": String(taskId), "title": title]))
    }

    // 补备注：按 taskId / 标题找任务，追加固定格式；找不到或有歧义都降级
    private static func autoAppendDetail(_ a: AutopilotAction, store: Store) -> AutoOutcome {
        let note = (a.args["note"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return AutoOutcome(ok: false, receipt: "❓ 缺少备注内容，没写") }
        guard let task = findTask(a.args, store: store) else {
            let key = (a.args["task"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return AutoOutcome(ok: false,
                               receipt: "❓ 没找到任务「\(key)」（不存在或重名），备注没写，等你确认")
        }
        let prevDetail = task.detail
        var t = task
        t.detail = prevDetail + "\n\n【邮件值守 \(DateUtil.today())】\(note)"
        store.saveTask(t)
        return AutoOutcome(ok: true,
                           receipt: "✅ 已在任务「\(task.title)」的描述里追加值守备注",
                           undo: AutopilotItem.encodeArgs(["taskId": String(task.id),
                                                           "prevDetail": prevDetail]))
    }

    // 存草稿：只落本机草稿箱，发送永远人工
    private static func autoSaveDraft(_ a: AutopilotAction, store: Store) -> AutoOutcome {
        let subject = (a.args["subject"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let body = a.args["body"] ?? ""
        guard !subject.isEmpty, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return AutoOutcome(ok: false, receipt: "❓ 草稿缺主题或正文，没存")
        }
        var accountId = Int64(a.args["accountId"] ?? "") ?? 0
        if accountId == 0 { accountId = store.configuredAccounts.first?.id ?? 0 }
        var d = MailDraft()
        d.accountId = accountId
        d.toAddr = (a.args["to"] ?? a.args["toAddr"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        d.subject = subject
        d.body = body
        d.tone = a.args["tone"] ?? "正式"
        d.status = "草稿"
        let draftId = store.saveMailDraft(d)
        let toNote = d.toAddr.isEmpty ? "" : "（收件人 \(d.toAddr)）"
        return AutoOutcome(ok: true,
                           receipt: "✅ 已存邮件草稿「\(subject)」\(toNote)（不会自动发送）",
                           undo: AutopilotItem.encodeArgs(["draftId": String(draftId)]))
    }

    /// 按 #id / 标题找任务：精确同名优先，其次双向包含且唯一命中；歧义或找不到 → nil
    private static func findTask(_ args: [String: String], store: Store) -> TaskItem? {
        if let raw = args["taskId"], let id = Int64(raw), id > 0,
           let t = store.tasks.first(where: { $0.id == id }) {
            return t
        }
        let key = (args["task"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        if let exact = store.tasks.first(where: { $0.title == key }) { return exact }
        let fuzzy = store.tasks.filter { $0.title.contains(key) || key.contains($0.title) }
        return fuzzy.count == 1 ? fuzzy.first : nil
    }

    private static func lastTaskID(title: String) -> Int64 {
        let last = Int64(DB.shared.query("SELECT last_insert_rowid() AS id").first?["id"] ?? "0") ?? 0
        if last > 0,
           !DB.shared.query("SELECT id FROM tasks WHERE id=? AND title=?", [last, title]).isEmpty {
            return last
        }
        // 兜底：按标题取最新一条（防止期间有别的插入把 last_insert_rowid 顶掉）
        return Int64(DB.shared.query("SELECT id FROM tasks WHERE title=? ORDER BY id DESC LIMIT 1",
                                     [title]).first?["id"] ?? "0") ?? 0
    }

    /// 模型给的日期归一化到 yyyy-MM-dd；解析不了就留空（不瞎填截止日）
    private static func normalizedDate(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if let d = DateUtil.parse(s) { return DateUtil.dayFmt.string(from: d) }
        return ""
    }

    private static func makeItem(mail: CandidateMail, runId: Int64, action: AutopilotAction,
                                 tier: String, status: String, receipt: String = "",
                                 undo: String = "") -> AutopilotItem {
        let title = action.title.isEmpty ? AutopilotPolicy.kindName(action.kind) : action.title
        return AutopilotItem(runId: runId, mailId: mail.id, mailSubject: mail.subject,
                             mailFrom: mail.fromLabel, kind: action.kind, title: title,
                             payload: AutopilotItem.encodeArgs(action.args), tier: tier,
                             status: status, receipt: receipt, undo: undo,
                             createdAt: DateUtil.now(),
                             decidedAt: status == "awaiting" ? "" : DateUtil.now())
    }

    /// 落一条动作条目；已执行（applied）的自动档条目要补写 decided_at。
    /// Store 的 INSERT 不带 decided_at 列，不补这一下记录页就看不出「什么时候执行的」。
    private static func insertItem(_ item: AutopilotItem, store: Store) -> Int64 {
        let id = store.autopilotInsertItem(item)
        if item.status != "awaiting" {
            var saved = item
            saved.id = id
            if saved.decidedAt.isEmpty { saved.decidedAt = DateUtil.now() }
            store.autopilotUpdateItem(saved)
        }
        return id
    }

    /// 标记邮件已值守 + 推进游标（两者必须一起写，否则会重复处理或漏处理）
    private static func markProcessed(_ mailId: Int64, store: Store) {
        store.autopilotMarkMailProcessed(id: mailId, at: DateUtil.now())
        DB.shared.metaSet(cursorKey, String(mailId))
    }

    // MARK: - 待确认动作：执行 / 忽略 / 撤销（DB 是唯一事实来源，全部幂等）

    /// 执行一条待确认动作。幂等：status 不是 awaiting 就直接返回「已处理」。
    /// 自动档降级项走 applyAuto（重试解析 + 写 undo），确认档走 ChiefExecutor（与卡片/电脑端同一执行器）。
    static func apply(itemId: Int64, store: Store) -> String {
        guard var item = store.autopilotItem(id: itemId) else {
            return "❌ 没找到这条值守动作（可能已被清理）"
        }
        guard item.status == "awaiting" else {
            return "⚠️ 这条已经处理过了：\(item.title)（\(item.statusName)）"
        }
        let action = AutopilotAction(kind: item.kind, title: item.title, args: item.args)

        if item.tier == "auto" {
            let outcome = applyAuto(action, store: store)
            if outcome.ok {
                item.status = "applied"
                item.receipt = outcome.receipt
                item.undo = outcome.undo
                item.decidedAt = DateUtil.now()
                store.autopilotUpdateItem(item)
                store.reloadAutopilot()
                return outcome.receipt
            }
            // 还是做不了（项目仍歧义 / 任务仍找不到）：保持 awaiting，把原因回给用户
            item.receipt = outcome.receipt
            store.autopilotUpdateItem(item)
            store.reloadAutopilot()
            return outcome.receipt
        }

        let receipt = ChiefExecutor.perform(ChiefAction(kind: item.kind, args: chiefArgs(for: item)),
                                            store: store)
        item.decidedAt = DateUtil.now()
        if receipt.hasPrefix("❌") {
            item.status = "failed"
            item.receipt = receipt
        } else if receipt.hasPrefix("❓") {
            // 需澄清：执行器没落库，保持待确认等本人补信息
            item.receipt = receipt
        } else {
            item.status = "applied"
            item.receipt = receipt
        }
        store.autopilotUpdateItem(item)
        store.reloadAutopilot()
        return receipt
    }

    /// 交给 ChiefExecutor 前对齐参数命名。
    /// 值守对外统一用 task（任务标题，见 AutopilotPolicy.requiredArgs），而执行器的
    /// set_task_status 认的是 title / taskId —— 不补这一下会出现「条目找到了、执行器说没找到」。
    private static func chiefArgs(for item: AutopilotItem) -> [String: String] {
        var args = item.args
        if item.kind == "set_task_status", args["title"] == nil, args["taskId"] == nil {
            let key = (args["task"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { args["title"] = key }
        }
        return args
    }

    /// 忽略：只改状态，不动任何业务数据。幂等。
    static func skip(itemId: Int64, store: Store) -> String {
        guard var item = store.autopilotItem(id: itemId) else {
            return "❌ 没找到这条值守动作（可能已被清理）"
        }
        guard item.status == "awaiting" else {
            return "⚠️ 这条已经处理过了：\(item.title)（\(item.statusName)）"
        }
        item.status = "skipped"
        item.receipt = "⏭ 已忽略，未改动任何数据"
        item.decidedAt = DateUtil.now()
        store.autopilotUpdateItem(item)
        store.reloadAutopilot()
        return "⏭ 已忽略：\(item.title)"
    }

    /// 撤销一条已执行的自动档动作（删任务 / 还原描述 / 删草稿）。幂等。
    static func undo(itemId: Int64, store: Store) -> String {
        guard var item = store.autopilotItem(id: itemId) else {
            return "❌ 没找到这条值守动作（可能已被清理）"
        }
        if item.status == "undone" {
            return "⚠️ 已经撤销过了，无需重复操作：\(item.title)"
        }
        guard item.status == "applied" else {
            return "❌ 只有已执行的自动项能撤销（当前：\(item.statusName)）"
        }
        let info = item.undoInfo
        guard item.tier == "auto", !info.isEmpty else {
            return "❌ 这条没有可用的撤销信息（可能是确认档动作，请手动处理）"
        }

        var result = ""
        switch item.kind {
        case "create_task":
            guard let tid = Int64(info["taskId"] ?? ""), tid > 0 else {
                return "❌ 撤销信息不完整（缺 taskId）"
            }
            if store.tasks.contains(where: { $0.id == tid }) {
                store.deleteTask(tid)
                result = "✅ 已删除值守新建的任务 #\(tid)"
            } else {
                result = "⚠️ 任务 #\(tid) 已不存在（可能被手动删了），无需撤销"
            }
        case "append_task_detail":
            guard let tid = Int64(info["taskId"] ?? "") else {
                return "❌ 撤销信息不完整（缺 taskId）"
            }
            guard var task = store.tasks.first(where: { $0.id == tid }) else {
                item.status = "undone"
                item.receipt = "⚠️ 原任务已不存在，备注无需还原"
                item.decidedAt = DateUtil.now()
                store.autopilotUpdateItem(item)
                store.reloadAutopilot()
                return item.receipt
            }
            task.detail = info["prevDetail"] ?? ""
            store.saveTask(task)
            result = "✅ 已还原任务「\(task.title)」的描述"
        case "save_mail_draft":
            guard let did = Int64(info["draftId"] ?? ""), did > 0 else {
                return "❌ 撤销信息不完整（缺 draftId）"
            }
            if store.mailDrafts.contains(where: { $0.id == did }) {
                store.deleteMailDraft(did)
                result = "✅ 已删除值守存的邮件草稿"
            } else {
                result = "⚠️ 草稿已不存在（可能被手动删了），无需撤销"
            }
        default:
            return "❌ 这个动作不支持撤销：\(item.kindName)"
        }

        item.status = "undone"
        item.receipt = result
        item.decidedAt = DateUtil.now()
        store.autopilotUpdateItem(item)
        store.reloadAutopilot()
        return result
    }

    // MARK: - 确认卡推送（失败降级系统通知，绝不静默丢）

    /// 把本轮待确认项推飞书。返回写进 run 汇总的一句话。
    /// 飞书未启用 / 没有会话 / 发送失败 → 系统通知兜底（设置页 route）。
    private static func pushAwaiting(_ items: [AutopilotItem]) async -> String {
        // 飞书确认卡只处理 confirm 档（Card 的按钮回写的是「执行/忽略」确认语义），
        // 自动档降级项只能由本人在设置页手点，所以单独发系统通知提醒，别混进卡片。
        let confirmItems = items.filter { $0.tier == "confirm" }
        let headline = "邮件值守：\(items.count) 项待确认"
        let body = items.prefix(3).map { "\($0.kindName)·\($0.title)" }.joined(separator: "；")

        guard !confirmItems.isEmpty else {
            Notifier.post(title: headline, body: body, route: "settings")
            return "\(items.count) 项降级待确认，已发系统通知（飞书卡只推确认档）"
        }
        guard FeishuService.loadConfig().enabled else {
            Notifier.post(title: headline, body: body, route: "settings")
            return "飞书未启用，已改发系统通知"
        }
        guard FeishuService.firstMappedChatId() != nil else {
            Notifier.post(title: headline, body: body, route: "settings")
            return "还没有飞书会话，已改发系统通知"
        }
        if let error = await FeishuService.shared.pushAutopilotItems(confirmItems) {
            Notifier.post(title: headline, body: "\(body)（卡片发送失败：\(error)）", route: "settings")
            return "飞书确认卡发送失败（\(error)），已改发系统通知"
        }
        return "确认卡已推送到飞书（\(confirmItems.count) 项）"
    }

    // MARK: - 离线自检：--autopilot-smoke
    //
    // 不联网、不碰真实数据：注入假模型响应跑完整链路，断言解析容错 / 白名单 / 分级落库 /
    // 待确认拦停 / 幂等 / apply / skip / undo / 失败重试 / 清理，退出码由 AppShell 决定。
    // 所有测试数据按「起始 MAX(id) 之后」的记录删掉，meta 里的开关与游标原样还原。

    static func smoke(store: Store) async -> Bool {
        var ok = true
        func check(_ cond: Bool, _ label: String) {
            print("AUTOPILOT \(cond ? "OK  " : "FAIL") \(label)")
            if !cond { ok = false }
        }
        func maxID(_ table: String) -> Int64 {
            Int64(DB.shared.query("SELECT COALESCE(MAX(id),0) AS m FROM \(table)").first?["m"] ?? "0") ?? 0
        }
        let stamp = "\(Int(Date().timeIntervalSince1970))"
        let db = DB.shared

        // 备份 meta：自检不能把用户真实的开关 / 游标改坏
        let oldEnabled = db.metaGet(enabledKey)
        let oldCursor = db.metaGet(cursorKey)
        let oldBatch = db.metaGet(batchKey)
        func restoreMeta(_ key: String, _ old: String?) {
            if let old { db.metaSet(key, old) }
            else { db.run("DELETE FROM meta WHERE key=?", [key]) }
        }

        // 基线：跑完按 id > 基线 删掉自建数据
        let baseMails = maxID("mails")
        let baseTasks = maxID("tasks")
        let baseDrafts = maxID("mail_drafts")
        let baseItems = maxID("autopilot_items")
        let baseRuns = maxID("autopilot_runs")

        store.reload()
        store.reloadMail()
        store.reloadAutopilot()

        // 1) parsePlan 纯函数：围栏 + 前后废话也要能解析出来
        let fenced = """
        好的，我先判断一下：
        ```json
        {"relevant": true, "summary": "客户催文档", "actions": [
          {"kind": "create_task", "title": "补接口文档", "args": {"title": "补接口文档", "priority": "高"}},
          {"kind": "save_mail_draft", "title": "回信", "args": {"subject": "收到", "body": "周五前给。"}}
        ]}
        ```
        以上。
        """
        let p1 = parsePlan(fenced)
        check(p1 != nil && p1?.relevant == true && p1?.actions.count == 2,
              "parsePlan 剥围栏+取 JSON  actions=\(p1?.actions.count ?? -1)")

        // 2) parsePlan 垃圾文本 → nil（不瞎猜）
        check(parsePlan("抱歉，这封邮件我判断不了。") == nil, "parsePlan 无 JSON → nil")

        // 3) parsePlan 白名单 + 必填参数：非法 kind / 缺参的整条丢弃
        let dirty = """
        {"relevant": true, "summary": "两个请求", "actions": [
          {"kind": "delete_all_tasks", "title": "删库", "args": {}},
          {"kind": "create_task", "title": "缺标题", "args": {"priority": "高"}},
          {"kind": "set_task_status", "title": "改状态", "args": {"task": "某任务", "status": "待评审"}}
        ]}
        """
        let p2 = parsePlan(dirty)
        check(p2 != nil && p2?.actions.count == 1 && p2?.actions.first?.kind == "set_task_status",
              "parsePlan 白名单/必填参数过滤  actions=\(p2?.actions.count ?? -1)")

        // 4) parsePlan relevant=false → 不产生动作
        let irrelevant = #"{"relevant": false, "summary": "营销邮件", "actions": [{"kind": "create_task", "title": "x", "args": {"title": "x"}}]}"#
        let p3 = parsePlan(irrelevant)
        check(p3 != nil && p3?.relevant == false && p3?.actions.isEmpty == true,
              "parsePlan relevant=false → 动作清空")

        // 5) 关掉值守 → 整轮跳过（不扫邮件）
        setEnabled(false, store: store)
        let offRun = await run(store: store, trigger: "smoke")
        check(offRun.status == "skipped" && offRun.scanned == 0, "值守关闭时整轮跳过 status=\(offRun.status)")
        setEnabled(true, store: store)

        // 准备测试数据：先锚定游标到当前最大邮件 id，再插测试邮件（模拟"开启之后来的新邮件"）
        db.metaSet(cursorKey, String(baseMails))

        // 已有任务：用于 append_task_detail 与确认档改状态
        var seedTask = TaskItem(title: "值守自检任务-\(stamp)")
        seedTask.detail = "原始描述"
        seedTask.status = "待办"
        store.saveTask(seedTask)

        // 假模型：按邮件主题返回固定 JSON（完全不联网）
        let autoJSON = """
        {"relevant": true, "summary": "客户要求补文档、加备注并回信", "actions": [
          {"kind": "create_task", "title": "补接口文档", "args": {"title": "值守自检-新建任务-\(stamp)", "priority": "高", "dueDate": "\(DateUtil.day(offset: 7))"}},
          {"kind": "append_task_detail", "title": "补任务备注", "args": {"task": "值守自检任务-\(stamp)", "note": "客户要求周五前给"}},
          {"kind": "save_mail_draft", "title": "存回复草稿", "args": {"subject": "回复：文档安排-\(stamp)", "body": "周五前给到。"}}
        ]}
        """
        let confirmJSON = """
        {"relevant": true, "summary": "要求改状态并顺延截止日", "actions": [
          {"kind": "set_task_status", "title": "状态改待评审", "args": {"task": "值守自检任务-\(stamp)", "status": "待评审"}},
          {"kind": "update_task", "title": "截止日顺延", "args": {"task": "值守自检任务-\(stamp)", "dueDate": "2099-12-31"}}
        ]}
        """
        let dirtyJSON = """
        收到，两个请求：
        ```json
        {"relevant": true, "summary": "两个请求", "actions": [
          {"kind": "delete_all_tasks", "title": "删库", "args": {}},
          {"kind": "create_task", "title": "缺标题", "args": {"priority": "高"}}
        ]}
        ```
        """
        let irrelevantJSON = #"{"relevant": false, "summary": "系统通知，与工作无关", "actions": []}"#
        let degradedJSON = """
        {"relevant": true, "summary": "要求在某个项目下建任务", "actions": [
          {"kind": "create_task", "title": "建任务", "args": {"title": "值守自检-降级任务-\(stamp)", "projectName": "绝对不存在的项目XYZ"}}
        ]}
        """
        // 邮件正文带「仅供参考」：确认档动作必须被抑制，不能变成要本人拍的卡
        let suppressJSON = """
        {"relevant": true, "summary": "顺手改个状态", "actions": [
          {"kind": "set_task_status", "title": "顺手改状态", "args": {"task": "值守自检任务-\(stamp)", "status": "已完成"}}
        ]}
        """
        let responder: (String, String) async throws -> String = { _, user in
            if user.contains("值守自检-失败") { throw AIError.notConfigured }
            if user.contains("值守自检-自动") { return autoJSON }
            if user.contains("值守自检-确认") { return confirmJSON }
            if user.contains("值守自检-垃圾") { return dirtyJSON }
            if user.contains("值守自检-无关") { return irrelevantJSON }
            if user.contains("值守自检-项目") { return degradedJSON }
            if user.contains("值守自检-抑制") { return suppressJSON }
            return irrelevantJSON
        }

        // 插 6 封测试邮件（自动 / 确认 / 垃圾输出 / 无关 / 项目降级 / 强信号抑制）
        let mailAuto = store.saveMail(MailItem(accountId: 0, subject: "值守自检-自动-\(stamp)",
                                               fromName: "客户", fromAddr: "client@example.com",
                                               toAddrs: "me@example.com", mailDate: DateUtil.now(),
                                               body: "周五前把接口文档补一下，顺便回我一封。", folder: "收件箱"))
        let mailConfirm = store.saveMail(MailItem(accountId: 0, subject: "值守自检-确认-\(stamp)",
                                                 fromName: "客户", fromAddr: "client@example.com",
                                                 toAddrs: "me@example.com", mailDate: DateUtil.now(),
                                                 body: "把登录接口那个任务状态改成待评审，截止日顺延。", folder: "收件箱"))
        let mailDirty = store.saveMail(MailItem(accountId: 0, subject: "值守自检-垃圾-\(stamp)",
                                               fromName: "通知", fromAddr: "noreply@example.com",
                                               toAddrs: "me@example.com", mailDate: DateUtil.now(),
                                               body: "这是一封模型容易乱输出的邮件。", folder: "收件箱"))
        let mailIrrelevant = store.saveMail(MailItem(accountId: 0, subject: "值守自检-无关-\(stamp)",
                                                     fromName: "系统", fromAddr: "notice@example.com",
                                                     toAddrs: "me@example.com", mailDate: DateUtil.now(),
                                                     body: "您的账单已生成。", folder: "收件箱"))
        let mailProject = store.saveMail(MailItem(accountId: 0, subject: "值守自检-项目-\(stamp)",
                                                  fromName: "客户", fromAddr: "client@example.com",
                                                  toAddrs: "me@example.com", mailDate: DateUtil.now(),
                                                  body: "在「绝对不存在的项目XYZ」下面建个任务。", folder: "收件箱"))
        let mailSuppress = store.saveMail(MailItem(accountId: 0, subject: "值守自检-抑制-\(stamp)",
                                                   fromName: "同事", fromAddr: "mate@example.com",
                                                   toAddrs: "me@example.com", mailDate: DateUtil.now(),
                                                   body: "同步一下进度，仅供参考，无需处理。", folder: "收件箱"))
        let testMailIds = [mailAuto, mailConfirm, mailDirty, mailIrrelevant, mailProject, mailSuppress]
        check(testMailIds.allSatisfy { $0 > 0 }, "测试邮件入库 6 封")

        // 第一轮：注入假模型，走完整流水线
        let run1 = await run(store: store, trigger: "smoke", responder: responder)
        print("AUTOPILOT run 1 scanned=\(run1.scanned) applied=\(run1.applied) awaiting=\(run1.awaiting) failed=\(run1.failed) status=\(run1.status)")
        check(run1.scanned == 6 && run1.failed == 0 && run1.status == "ok",
              "第一轮扫描 6 封且无失败 scanned=\(run1.scanned) status=\(run1.status)")
        check(run1.applied == 3, "自动档落库 3 条 applied=\(run1.applied)")
        check(run1.awaiting == 3, "待确认 3 条（2 条确认档 + 1 条项目解析失败降级）awaiting=\(run1.awaiting)")
        check(run1.summary.contains("丢弃 1 条不合规动作"), "强信号「仅供参考」抑制了确认档动作 summary=\(run1.summary)")

        store.reloadAutopilot()
        let items = store.autopilotItems.filter { $0.id > baseItems }
        check(items.count == 6, "action 条目全部落库 count=\(items.count)")
        check(items.filter { $0.tier == "auto" && $0.status == "applied" }.count == 3, "3 条自动档已执行")
        check(!items.contains { $0.mailSubject.contains("值守自检-抑制") }, "被抑制的邮件没有产生任何条目")

        // 自动档：任务真的建了、备注真的追加了、草稿真的存了
        guard let createItem = items.first(where: { $0.kind == "create_task" && $0.status == "applied" }),
              let appendItem = items.first(where: { $0.kind == "append_task_detail" }),
              let draftItem = items.first(where: { $0.kind == "save_mail_draft" }),
              let statusItem = items.first(where: { $0.kind == "set_task_status" }),
              let updateItem = items.first(where: { $0.kind == "update_task" }),
              let degradedItem = items.first(where: { $0.kind == "create_task" && $0.status == "awaiting" })
        else {
            check(false, "取出自动档/待确认条目失败")
            cleanupSmoke(store: store, baseMails: baseMails, baseTasks: baseTasks,
                         baseDrafts: baseDrafts, baseItems: baseItems, baseRuns: baseRuns,
                         restoreEnabled: oldEnabled, restoreCursor: oldCursor, restoreBatch: oldBatch)
            print("AUTOPILOT done ok=false")
            return false
        }

        let createdTaskId = Int64(createItem.undoInfo["taskId"] ?? "") ?? 0
        check(createdTaskId > 0, "撤销信息记下了 taskId=\(createdTaskId)")
        check(!db.query("SELECT id FROM tasks WHERE id=? AND title=?",
                        [createdTaskId, "值守自检-新建任务-\(stamp)"]).isEmpty, "自动档任务已落库")

        let seedTaskDetail = db.query("SELECT detail FROM tasks WHERE id=?",
                                      [seedTaskID(in: store, title: seedTask.title)]).first?["detail"] ?? ""
        check(seedTaskDetail.contains("【邮件值守 \(DateUtil.today())】"), "自动档备注已追加到任务描述")
        check(!db.query("SELECT id FROM mail_drafts WHERE id=?",
                        [Int64(draftItem.undoInfo["draftId"] ?? "") ?? 0]).isEmpty, "自动档草稿已落库")

        // 待确认不落库：seed 任务状态没被改、截止日没被改
        let seedId = seedTaskID(in: store, title: seedTask.title)
        let beforeStatus = db.query("SELECT status FROM tasks WHERE id=?", [seedId]).first?["status"] ?? ""
        check(beforeStatus == "待办", "待确认动作没有直接落库（任务状态仍是待办）status=\(beforeStatus)")

        // 邮件已标记值守
        let marked = testMailIds.filter { id in
            !(db.query("SELECT autopilot_at FROM mails WHERE id=?", [id]).first?["autopilot_at"] ?? "").isEmpty
        }
        check(marked.count == 6, "6 封邮件都已标记 autopilot_at marked=\(marked.count)")

        // 第二轮：同一批邮件不重复处理（游标 + autopilot_at 双保险）
        let run2 = await run(store: store, trigger: "smoke", responder: responder)
        check(run2.scanned == 0, "第二轮幂等 scanned=\(run2.scanned)")
        store.reloadAutopilot()
        check(store.autopilotItems.filter { $0.id > baseItems }.count == 6, "第二轮没有新增 action 条目")

        // apply：确认档执行一次 → 任务状态真的变了
        let applyReceipt = apply(itemId: statusItem.id, store: store)
        check(applyReceipt.hasPrefix("✅"), "apply 待确认动作 receipt=\(applyReceipt.prefix(24))")
        let afterStatus = db.query("SELECT status FROM tasks WHERE id=?", [seedId]).first?["status"] ?? ""
        check(afterStatus == "待评审", "apply 后任务状态已落库 status=\(afterStatus)")
        store.reloadAutopilot()
        check(store.autopilotItem(id: statusItem.id)?.status == "applied", "apply 后条目状态 applied")

        // apply 幂等：再点一次不重复执行
        let applyAgain = apply(itemId: statusItem.id, store: store)
        check(applyAgain.contains("已经处理过"), "apply 幂等 receipt=\(applyAgain)")
        check((db.query("SELECT status FROM tasks WHERE id=?", [seedId]).first?["status"] ?? "") == "待评审",
              "apply 重入没有副作用")

        // skip：忽略不落库，且幂等
        let skipReceipt = skip(itemId: updateItem.id, store: store)
        store.reloadAutopilot()
        check(skipReceipt.contains("已忽略") && store.autopilotItem(id: updateItem.id)?.status == "skipped",
              "skip 只改状态 → \(store.autopilotItem(id: updateItem.id)?.status ?? "-")")
        check((db.query("SELECT due_date FROM tasks WHERE id=?", [seedId]).first?["due_date"] ?? "").isEmpty,
              "skip 后业务数据没动（截止日仍为空）")
        check(skip(itemId: updateItem.id, store: store).contains("已经处理过"), "skip 幂等")

        // undo 自动建任务：任务被删掉，且不能重复撤销
        let undoCreate = undo(itemId: createItem.id, store: store)
        check(undoCreate.hasPrefix("✅")
                && db.query("SELECT id FROM tasks WHERE id=?", [createdTaskId]).isEmpty, "undo 建任务 → 已删除")
        check(undo(itemId: createItem.id, store: store).contains("已经撤销过"), "undo 幂等")

        // undo 补备注：描述还原成原值
        let undoAppend = undo(itemId: appendItem.id, store: store)
        let restoredDetail = db.query("SELECT detail FROM tasks WHERE id=?", [seedId]).first?["detail"] ?? ""
        check(undoAppend.hasPrefix("✅") && restoredDetail == "原始描述", "undo 补备注 → 描述已还原")

        // undo 存草稿：草稿被删
        let undoDraft = undo(itemId: draftItem.id, store: store)
        let draftCount = db.query("SELECT id FROM mail_drafts WHERE id=?",
                                  [Int64(draftItem.undoInfo["draftId"] ?? "") ?? 0]).count
        check(undoDraft.hasPrefix("✅") && draftCount == 0, "undo 存草稿 → 已删除")

        // 自动档降级项：项目名解析不了 → 保持 awaiting，apply 也不会瞎建
        check(degradedItem.status == "awaiting" && degradedItem.tier == "auto", "项目解析失败 → 降级待确认")
        let degradedApply = apply(itemId: degradedItem.id, store: store)
        check(degradedApply.hasPrefix("❓")
                && db.query("SELECT id FROM tasks WHERE title=?", ["值守自检-降级任务-\(stamp)"]).isEmpty,
              "降级项 apply 仍不瞎建 receipt=\(degradedApply.prefix(20))")

        // 失败路径：模型调用抛错 → run failed、邮件不标记（下轮重试）
        let failMail = store.saveMail(MailItem(accountId: 0, subject: "值守自检-失败-\(stamp)",
                                               fromName: "客户", fromAddr: "client@example.com",
                                               toAddrs: "me@example.com", mailDate: DateUtil.now(),
                                               body: "这封会让假模型抛错。", folder: "收件箱"))
        let run3 = await run(store: store, trigger: "smoke", responder: responder)
        let failMarked = !(db.query("SELECT autopilot_at FROM mails WHERE id=?", [failMail]).first?["autopilot_at"] ?? "").isEmpty
        check(run3.failed == 1 && run3.status == "failed" && !failMarked,
              "模型失败 → run failed 且邮件留待重试 status=\(run3.status) marked=\(failMarked)")

        // 清理：删掉本轮自建数据（按 id > 基线），还原 meta
        cleanupSmoke(store: store, baseMails: baseMails, baseTasks: baseTasks,
                     baseDrafts: baseDrafts, baseItems: baseItems, baseRuns: baseRuns,
                     restoreEnabled: oldEnabled, restoreCursor: oldCursor, restoreBatch: oldBatch)
        db.run("DELETE FROM mails WHERE id > ?", [baseMails])
        store.reload(); store.reloadMail(); store.reloadAutopilot()

        check(db.query("SELECT id FROM mails WHERE id > ?", [baseMails]).isEmpty
                && db.query("SELECT id FROM tasks WHERE id > ?", [baseTasks]).isEmpty
                && db.query("SELECT id FROM mail_drafts WHERE id > ?", [baseDrafts]).isEmpty,
              "测试数据（邮件/任务/草稿）已清理")
        check(db.query("SELECT id FROM autopilot_items WHERE id > ?", [baseItems]).isEmpty
                && db.query("SELECT id FROM autopilot_runs WHERE id > ?", [baseRuns]).isEmpty,
              "测试数据（值守条目/运行记录）已清理")
        check(db.metaGet(enabledKey) == oldEnabled && db.metaGet(cursorKey) == oldCursor,
              "meta 开关/游标已还原 enabled=\(db.metaGet(enabledKey) ?? "nil")")

        print("AUTOPILOT done ok=\(ok)")
        return ok
    }

    /// 清理自检产生的业务数据（邮件在调用处单独删，因为它还用来做失败路径断言）
    private static func cleanupSmoke(store: Store, baseMails: Int64, baseTasks: Int64,
                                     baseDrafts: Int64, baseItems: Int64, baseRuns: Int64,
                                     restoreEnabled: String?, restoreCursor: String?,
                                     restoreBatch: String?) {
        let db = DB.shared
        db.run("DELETE FROM tasks WHERE id > ?", [baseTasks])
        db.run("DELETE FROM mail_drafts WHERE id > ?", [baseDrafts])
        db.run("DELETE FROM mails WHERE id > ?", [baseMails])
        db.run("DELETE FROM autopilot_items WHERE id > ?", [baseItems])
        db.run("DELETE FROM autopilot_runs WHERE id > ?", [baseRuns])
        if let restoreEnabled { db.metaSet(enabledKey, restoreEnabled) }
        else { db.run("DELETE FROM meta WHERE key=?", [enabledKey]) }
        if let restoreCursor { db.metaSet(cursorKey, restoreCursor) }
        else { db.run("DELETE FROM meta WHERE key=?", [cursorKey]) }
        if let restoreBatch { db.metaSet(batchKey, restoreBatch) }
        else { db.run("DELETE FROM meta WHERE key=?", [batchKey]) }
        store.reload()
        store.reloadMail()
        store.reloadAutopilot()
    }

    /// 按标题取任务 id（自检断言用；走 DB 避免 Store 缓存时序问题）
    private static func seedTaskID(in store: Store, title: String) -> Int64 {
        Int64(DB.shared.query("SELECT id FROM tasks WHERE title=? ORDER BY id DESC LIMIT 1",
                              [title]).first?["id"] ?? "0") ?? 0
    }
}
