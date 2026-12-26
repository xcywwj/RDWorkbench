import Foundation

// 晨报 / 收工编排器：固定管线、固定顺序、固定产出，不让模型自由发挥（可复现、token 可控）。
//
// 为什么不做成「技能」：技能只能被 AI 触发或人工执行，Scheduler 没有跑技能的分支；
// 而且技能白名单只有只读动作，写不了 reports、发不了通知、连不了双机 SSH。所以这里做成服务。
//
// 晨报：收信 → Git 摘要 → 服务器健康（只读命令）→ 今日任务/日程/风险/值守 → 一次 AI 汇总
//       → 落 reports(kind=晨报) + ai_runs → 通知 + 飞书
// 收工：Git 摘要 → 今日任务变化 → 待办遗留 → 明日日程 → 值守成果 → AI 汇总（今日总结 + 明日计划）
//
// 维护注意：
//   · 每个外部步骤独立降级：邮件/Git/SSH 失败只记「不可用」，不阻断整份报告；
//   · 服务器命令只读（uptime / df），不写任何远端；逐台 10 秒超时，2 台最多 ~20 秒；
//   · AI 失败时直接落「素材版」，不丢内容；AI 结果只写 reports，不改业务表；
//   · 每天只跑一次靠 meta 日期去重（morning_brief_date / evening_wrap_date），不改 schedules 表结构；
//   · 手动/CLI 重跑会覆盖当天同 kind 的报告，不产生一堆重复条目；
//   · 纯函数（时间窗口 / 标题 / 摘要行 / 去重键）是单测覆盖点，改动注意 tests/unit。

// MARK: - 模式

enum BriefingMode: String, CaseIterable {
    case morning
    case evening

    /// 与 Scheduler 的 session slug 一致
    var slug: String { self == .morning ? "morning-brief" : "evening-wrap" }
    var reportKind: String { self == .morning ? "晨报" : "工作总结" }
    var displayName: String { self == .morning ? "晨报" : "收工总结" }
    var icon: String { self == .morning ? "sun.max" : "moon.stars" }
    /// 每日去重用的 meta 键
    var dedupKey: String { self == .morning ? "morning_brief_date" : "evening_wrap_date" }
    /// 每天固定执行时间（HH:mm）存 meta 的键
    var timeKey: String { self == .morning ? "morning_brief_at" : "evening_wrap_at" }
    /// 默认时间：上班 08:30 / 下班 18:00
    var defaultTime: String { self == .morning ? "08:30" : "18:00" }
    /// 错过时间后最多补跑多久（分钟）：晨报 4 小时、收工 5 小时；再晚今天就不跑了
    var maxDelayMinutes: Int { self == .morning ? 240 : 300 }
    /// 可选的每日时间（30 分钟一档）
    var timeChoices: [Int] {
        self == .morning
            ? stride(from: 6 * 60, through: 11 * 60 + 30, by: 30).map { $0 }
            : stride(from: 17 * 60, through: 22 * 60 + 30, by: 30).map { $0 }
    }

    static func fromSlug(_ slug: String) -> BriefingMode? {
        allCases.first { $0.slug == slug }
    }
}

struct BriefingOutcome {
    var ok = true
    var reportId: Int64 = 0
    var title = ""
    var summary = ""
    var usedAI = false
    var tokens = 0
    var duration: TimeInterval = 0
    var material = ""
    var errorText = ""
}

// MARK: - 编排器

enum MorningBrief {

    // MARK: 纯函数（单测覆盖）

    /// 配置的每日执行时间文本（默认 08:30 / 18:00）
    static func startText(_ mode: BriefingMode) -> String {
        guard let raw = DB.shared.metaGet(mode.timeKey),
              let m = QuietHours.parseMinutes(raw) else { return mode.defaultTime }
        return QuietHours.format(m)
    }

    /// 设置每日执行时间；非法格式返回 false 且不落库
    @discardableResult
    static func setStart(_ mode: BriefingMode, _ text: String) -> Bool {
        guard let m = QuietHours.parseMinutes(text) else { return false }
        DB.shared.metaSet(mode.timeKey, QuietHours.format(m))
        return true
    }

    /// 到点判定（纯函数）：now 已过当天配置时间，且没有超过补跑窗口。
    /// 用「分钟数」而不是小时，避免 08:30 这类半点配置永远不触发。
    static func due(now: Date, startMinutes: Int, maxDelayMinutes: Int,
                    calendar: Calendar = .current) -> Bool {
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        return minute >= startMinutes && minute < startMinutes + maxDelayMinutes
    }

    // MARK: 工作日判定

    /// 「仅工作日推送」开关（默认开）：周末不自动生成、不推送。
    /// 只拦自动调度，手动「一键生成」和 CLI 仍可随时跑——周末想补一份不会被挡住。
    static let weekdaysOnlyKey = "briefing_weekdays_only"

    static var weekdaysOnly: Bool { (DB.shared.metaGet(weekdaysOnlyKey) ?? "1") != "0" }

    static func setWeekdaysOnly(_ on: Bool) { DB.shared.metaSet(weekdaysOnlyKey, on ? "1" : "0") }

    /// 纯函数：周六/周日返回 false（按 Calendar 的 weekday，1=周日、7=周六）
    static func isWorkday(now: Date, calendar: Calendar = .current) -> Bool {
        let wd = calendar.component(.weekday, from: now)
        return wd != 1 && wd != 7
    }

    /// 自动调度是否该在今天跑：周末且开了「仅工作日」→ 不跑
    static func allowedToday(now: Date, calendar: Calendar = .current) -> Bool {
        guard weekdaysOnly else { return true }
        return isWorkday(now: now, calendar: calendar)
    }

    // MARK: 工作时段（上下班时间）

    /// 工作时段：只在这个区间内检测与推送，下班后和上班前不打扰。
    /// 存 meta，缺省 09:00–18:00（用户口径：早上 9 点到晚上 6 点）。
    static let workStartKey = "briefing_work_start"
    static let workEndKey = "briefing_work_end"
    static let defaultWorkStart = "09:00"
    static let defaultWorkEnd = "18:00"

    static var workStartText: String {
        guard let raw = DB.shared.metaGet(workStartKey), let m = QuietHours.parseMinutes(raw) else {
            return defaultWorkStart
        }
        return QuietHours.format(m)
    }

    static var workEndText: String {
        guard let raw = DB.shared.metaGet(workEndKey), let m = QuietHours.parseMinutes(raw) else {
            return defaultWorkEnd
        }
        return QuietHours.format(m)
    }

    @discardableResult
    static func setWorkStart(_ text: String) -> Bool {
        guard let m = QuietHours.parseMinutes(text) else { return false }
        DB.shared.metaSet(workStartKey, QuietHours.format(m))
        return true
    }

    @discardableResult
    static func setWorkEnd(_ text: String) -> Bool {
        guard let m = QuietHours.parseMinutes(text) else { return false }
        DB.shared.metaSet(workEndKey, QuietHours.format(m))
        return true
    }

    /// 纯函数：now 是否落在 [start, end) 内。start >= end 视为配置无效 → 不拦截（不把人挡在外面）。
    static func inWorkingHours(now: Date, start: String, end: String,
                               calendar: Calendar = .current) -> Bool {
        guard let s = QuietHours.parseMinutes(start),
              let e = QuietHours.parseMinutes(end), s != e else { return true }
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        // 结束时间按“含”处理：18:00 这个 tick 必须能跑收工，否则永远错过
        if s < e { return minute >= s && minute <= e }
        return minute >= s || minute < e   // 跨天（如 22:00–06:00）
    }

    /// 当前是否在工作时段
    static func inWorkingHours(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        inWorkingHours(now: now, start: workStartText, end: workEndText, calendar: calendar)
    }

    /// 「09:00–18:00」展示用
    static var workWindowText: String { "\(workStartText)–\(workEndText)" }

    /// 调度器判断：到点 + 今天还没跑过 + 今天该跑（周末默认跳过）+ 处于工作时段
    static func shouldRun(_ mode: BriefingMode, now: Date, calendar: Calendar = .current) -> Bool {
        guard allowedToday(now: now, calendar: calendar) else { return false }
        guard inWorkingHours(now: now, calendar: calendar) else { return false }
        guard !alreadyRanToday(mode) else { return false }
        guard let start = QuietHours.parseMinutes(startText(mode)) else { return false }
        return due(now: now, startMinutes: start, maxDelayMinutes: mode.maxDelayMinutes, calendar: calendar)
    }

    /// 报告标题：晨报·2026-11-02 / 收工·2026-11-02
    static func title(_ mode: BriefingMode, today: String) -> String {
        mode == .morning ? "晨报·\(today)" : "收工·\(today)"
    }

    /// 今天是否已经自动跑过（手动/CLI 重跑不受这个限制）
    static func alreadyRanToday(_ mode: BriefingMode, today: String = DateUtil.today()) -> Bool {
        DB.shared.metaGet(mode.dedupKey) == today
    }

    /// 取正文第一行可用文字做通知/飞书摘要
    static func oneLine(_ text: String, max: Int = 90) -> String {
        for raw in text.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            while line.hasPrefix("#") || line.hasPrefix(">") || line.hasPrefix("-") || line.hasPrefix("*") {
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            guard !line.isEmpty else { continue }
            line = plainInline(line)
            guard !line.isEmpty else { continue }
            return line.count > max ? String(line.prefix(max)) + "…" : line
        }
        return ""
    }

    /// 行内 markdown → 纯文本（通知/飞书纯文本兜底用；卡片走 Markdown 渲染，不需要这个）
    static func plainInline(_ text: String) -> String {
        var s = text
        for token in ["**", "__", "`", "*", "_"] {
            s = s.replacingOccurrences(of: token, with: "")
        }
        // [文字](链接) → 文字
        while let open = s.firstIndex(of: "["), let mid = s[open...].firstIndex(of: "]"),
              s.index(after: mid) < s.endIndex, s[s.index(after: mid)] == "(",
              let close = s[s.index(after: mid)...].firstIndex(of: ")") {
            let label = String(s[s.index(after: open)..<mid])
            s.replaceSubrange(open...close, with: label)
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    // MARK: 主入口

    @MainActor
    static func run(mode: BriefingMode, store: Store, trigger: String,
                    dryRun: Bool = false) async -> BriefingOutcome {
        let started = Date()
        let today = DateUtil.today()
        var out = BriefingOutcome(title: title(mode, today: today))

        // 1) 素材：邮件（仅晨报；收工用今天已同步过的结果）
        var parts: [String] = []
        if mode == .morning {
            parts.append(await mailSection(store: store, dryRun: dryRun))
        }

        // 2) 素材：Git 摘要
        let digest = await GitInsight.dailyDigest(store: store, online: !dryRun)
        parts.append("【代码提交与任务挂接】\n" + digest.material)

        // 3) 素材：服务器健康（只读命令）
        parts.append(await serverSection(store: store, dryRun: dryRun))

        // 4) 素材：本地业务上下文
        parts.append(localSection(mode: mode, store: store, today: today))

        out.material = parts.joined(separator: "\n\n")

        if dryRun {
            out.summary = "试运行：素材 \(out.material.count) 字（未联网、未调 AI、未落库）"
            out.duration = Date().timeIntervalSince(started)
            return out
        }

        // 5) AI 汇总（失败降级为素材直出）
        let content = await summarize(mode: mode, material: out.material, store: store, out: &out)

        // 6) 落 reports（当天同 kind 覆盖，不产生重复）
        let existing = store.reports.first { $0.kind == mode.reportKind && $0.reportDate == today }
        var report = existing ?? ReportItem()
        report.kind = mode.reportKind
        report.title = out.title
        report.content = content
        report.reportDate = today
        store.saveReport(report)
        out.reportId = store.reports.first { $0.kind == mode.reportKind && $0.reportDate == today }?.id ?? 0
        DB.shared.metaSet(mode.dedupKey, today)

        // 7) 通知 + 飞书（失败不影响报告）
        out.summary = oneLine(content)
        Notifier.post(title: "\(mode.displayName)已生成", body: out.summary, route: "reports")
        await pushFeishu(mode: mode, title: out.title, content: content)

        out.duration = Date().timeIntervalSince(started)
        return out
    }

    // MARK: 各段素材

    @MainActor
    private static func mailSection(store: Store, dryRun: Bool) async -> String {
        var lines = ["【邮件】"]
        let unread = store.mails.filter { $0.folder == "收件箱" && $0.isRead == 0 }.count
        guard !store.configuredAccounts.isEmpty else {
            lines.append("- 未配置邮箱账户")
            return lines.joined(separator: "\n")
        }
        if dryRun {
            lines.append("- 试运行：跳过同步；收件箱未读 \(unread) 封")
        } else {
            let r = await MailService.syncAll(store: store)
            lines.append("- \(r.accounts) 个账户同步完成，新邮件 \(r.newMails) 封")
            if !r.errors.isEmpty {
                lines.append("- 同步失败 \(r.errors.count) 项：\(r.errors.prefix(2).joined(separator: "；"))")
            }
            let unreadAfter = store.mails.filter { $0.folder == "收件箱" && $0.isRead == 0 }.count
            lines.append("- 收件箱未读 \(unreadAfter) 封")
        }
        // 未读里的告警/工作邮件更有价值，列前 6 封
        let important = store.mails
            .filter { $0.folder == "收件箱" && $0.isRead == 0 && ($0.label == "告警" || $0.label == "工作") }
            .sorted { $0.mailDate > $1.mailDate }
            .prefix(6)
        if !important.isEmpty {
            lines.append("- 未读重点：")
            for m in important {
                lines.append("  · [\(m.label)] \(m.fromName.isEmpty ? m.fromAddr : m.fromName)：\(m.subject)")
            }
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    private static func serverSection(store: Store, dryRun: Bool) async -> String {
        guard !store.servers.isEmpty else { return "【服务器健康】\n- 未配置服务器" }
        if dryRun {
            return "【服务器健康】\n- 试运行：跳过探测（\(store.servers.map(\.name).joined(separator: "、"))）"
        }
        var lines = ["【服务器健康】（只读：uptime / df，逐台 10 秒超时）"]
        for s in store.servers {
            let r = await SSHClient.run(s, command: "uptime; echo '---'; df -h / | tail -1", timeout: 10)
            if r.exitCode == 0 && !r.timedOut {
                let flat = r.output.replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                lines.append("- \(s.name)（\(s.host)）：\(String(flat.prefix(300)))")
                store.updateServerStatus(s.id, "可连接")
            } else {
                let reason = r.timedOut ? "超时" : (r.output.isEmpty ? "连接失败" : String(r.output.prefix(120)))
                lines.append("- \(s.name)（\(s.host)）：不可用（\(reason)）")
                store.updateServerStatus(s.id, "连接失败")
            }
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    private static func localSection(mode: BriefingMode, store: Store, today: String) -> String {
        let open = store.tasks.filter { TaskStatus.open.contains($0.status) }
        let risks = store.projects.filter { !$0.risk.isEmpty }
        let awaiting = store.autopilotAwaitingItems
        let todayRuns = store.autopilotRuns.filter { $0.startedAt.hasPrefix(today) }
        var lines: [String] = []

        if mode == .morning {
            let todayEvents = store.events
                .filter { $0.startAt.hasPrefix(today) }
                .sorted { $0.startAt < $1.startAt }
            lines.append("【今日任务】（未完成 \(open.count) 项）")
            for t in open.prefix(10) {
                lines.append("- \(t.title)｜\(t.status)｜\(t.dueDate.isEmpty ? "无截止" : "截止 \(t.dueDate)")")
            }
            if open.isEmpty { lines.append("- 无") }
            lines.append("【今日日程】（\(todayEvents.count) 条）")
            for e in todayEvents.prefix(8) {
                lines.append("- \(String(e.startAt.suffix(5))) \(e.title)\(e.place.isEmpty ? "" : " @\(e.place)")")
            }
            if todayEvents.isEmpty { lines.append("- 无") }
            lines.append("【项目风险】（\(risks.count) 个）")
            for p in risks.prefix(5) { lines.append("- \(p.name)：\(p.risk)") }
            if risks.isEmpty { lines.append("- 无") }
        } else {
            let changed = store.tasks
                .filter { $0.updatedAt.hasPrefix(today) }
                .sorted { $0.updatedAt > $1.updatedAt }
            let tomorrowEvents = store.events
                .filter { $0.startAt.hasPrefix(DateUtil.day(offset: 1)) }
                .sorted { $0.startAt < $1.startAt }
            lines.append("【今日任务进展】（有更新时间 \(changed.count) 条）")
            for t in changed.prefix(10) { lines.append("- \(t.title)｜\(t.status)") }
            if changed.isEmpty { lines.append("- 今日无任务状态变化") }
            lines.append("【遗留未完成】（\(open.count) 项）")
            for t in open.prefix(10) {
                lines.append("- \(t.title)｜\(t.status)｜\(t.dueDate.isEmpty ? "无截止" : "截止 \(t.dueDate)")")
            }
            if open.isEmpty { lines.append("- 无") }
            lines.append("【明日日程】（\(tomorrowEvents.count) 条）")
            for e in tomorrowEvents.prefix(8) {
                lines.append("- \(String(e.startAt.suffix(5))) \(e.title)")
            }
            if tomorrowEvents.isEmpty { lines.append("- 无") }
        }

        lines.append("【邮件值守】今日运行 \(todayRuns.count) 轮，待确认 \(awaiting.count) 条")
        for i in awaiting.prefix(6) {
            lines.append("- 待确认：\(i.title)（来自「\(i.mailSubject)」）")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: AI 汇总

    @MainActor
    private static func summarize(mode: BriefingMode, material: String, store: Store,
                                  out: inout BriefingOutcome) async -> String {
        guard !AIClient.loadConfig().apiKey.isEmpty else {
            out.errorText = "未配置 AI 服务"
            return "（未配置 AI 服务，以下为原始素材）\n\n" + material
        }
        let system = mode == .morning ? morningPrompt : eveningPrompt
        let started = Date()
        do {
            let r = try await AIClient.chat(system: system, user: material,
                                            maxTokens: mode == .morning ? 2200 : 2400)
            out.usedAI = true
            out.tokens = r.totalTokens
            AgentRunner.record(slug: mode.slug, store: store,
                               input: material, output: r.content,
                               tokens: r.totalTokens, duration: r.duration, model: r.model,
                               name: mode.displayName)
            return r.content
        } catch {
            out.errorText = error.localizedDescription
            AgentRunner.recordFailure(slug: mode.slug, store: store, input: material,
                                      error: error, duration: Date().timeIntervalSince(started),
                                      model: AIClient.loadConfig().model, name: mode.displayName)
            return "（AI 汇总失败：\(error.localizedDescription)，以下为原始素材）\n\n" + material
        }
    }

    private static let morningPrompt = """
    你是我的研发秘书。用简体中文 Markdown 写一份我在手机上 30 秒能读完的晨报，最多 320 字。
    第一句直接告诉我今天最该盯什么。然后写「先处理」，最多三条，每条含事项、为什么今天要管、建议的下一步。
    只有确有内容才追加「今天的安排」「在等你决定」「需要留意」，按时间列出今日会议，突出冲突、截止和真实异常。
    同一件事只出现一次。正常巡检、普通提交、无行动价值的计数和空栏目都省略。
    事实仅依据给出的材料。建议可以给优先顺序和处理方式，但用「建议」标明，不虚构进度、时间或负责人。
    如果关键数据没取到，用一行说清来源和影响，不把采集不到写成一切正常。
    """

    private static let eveningPrompt = """
    你是一个研发管理者的收工助理。只依据用户给出的材料写当天总结，不许编造材料里没有的信息。
    用中文 Markdown，控制在 500 字以内，结构固定：
    1. 今天完成了什么（按项目/任务归类，只写有证据的）
    2. 遗留与风险（未完成任务、逾期、待确认值守条目）
    3. 明天优先做的三件事（可执行、带具体对象名）
    4. 需要跟进的人或事（没有就写「无」）
    材料里没有的项写「无」。不要写客套话和总结陈词。
    """

    // MARK: 飞书

    /// 补发历史日报：不重新生成、不调 AI，只把库里已有的报告按原样推回飞书。
    /// 用于推送链路曾经失败（如 11-05/11-06 的 token 失效）后把漏掉的日报补上。
    /// 参数 days 表示补最近几天的报告；返回每条的推送结果。
    @MainActor
    static func resend(store: Store, days: Int = 3) async -> [String] {
        let cfg = FeishuService.loadConfig()
        guard cfg.enabled, !cfg.appId.isEmpty, !cfg.appSecret.isEmpty else {
            return ["❌ 飞书未配置或未启用"]
        }
        guard FeishuService.firstMappedChatId() != nil else {
            return ["❌ 没有已映射的飞书会话（请先在飞书里给机器人发过消息）"]
        }
        let cutoff = DateUtil.fmt.string(from: Date().addingTimeInterval(TimeInterval(-days * 86_400)))
        let targets = store.reports
            .filter { $0.reportDate >= String(cutoff.prefix(10)) }
            .sorted { $0.reportDate < $1.reportDate || ($0.reportDate == $1.reportDate && $0.kind < $1.kind) }
        guard !targets.isEmpty else { return ["没有可补发的报告（最近 \(days) 天）"] }
        var lines: [String] = []
        for r in targets {
            // kind 是「晨报 / 工作总结」，不是 slug；只用于日志语义，这里按 kind 反推
            let mode: BriefingMode = (r.kind == BriefingMode.morning.reportKind) ? .morning : .evening
            await pushFeishu(mode: mode, title: r.title, content: r.content)
            lines.append("\(r.reportDate) \(r.title)")
        }
        return lines
    }

    @MainActor
    private static func pushFeishu(mode: BriefingMode, title: String, content: String) async {
        let cfg = FeishuService.loadConfig()
        guard cfg.enabled, !cfg.appId.isEmpty, !cfg.appSecret.isEmpty else { return }
        guard let chatId = FeishuService.firstMappedChatId() else { return }
        // 夜间静默：报告照常落库，只是不往飞书推（早上可见）
        guard !QuietHours.current() else {
            FeishuService.log("briefing push skipped (quiet \(QuietHours.windowText)) title=\(title)")
            return
        }
        // 统一走富文本卡片（与总管事回复同一条管线：markdown → card，表格走原生 table）。
        // 不能直接 sendText：飞书纯文本不解析 markdown，手机上会看到一堆 ## 和 **。
        let body = "# \(title)\n\n" + content
        let err = await FeishuService.shared.sendCard(body, chatId: chatId)
        if let err {
            FeishuService.log("briefing card failed: \(err)；降级纯文本")
            // 降级结果必须落日志：之前这里是 `_ =`，纯文本也失败时日志只留一行「降级纯文本」，
            // 看起来像已经发了，实际两条都没出去（11-05、11-06 日报丢失时无从判断）。
            if let textErr = await FeishuService.shared.sendText("\(title)\n\n" + String(content.prefix(1500)), chatId: chatId) {
                FeishuService.log("briefing text failed: \(textErr)；本次推送整体失败")
            } else {
                FeishuService.log("briefing text sent chat=\(chatId) title=\(title)")
            }
        } else {
            FeishuService.log("briefing card sent chat=\(chatId) title=\(title)")
        }
    }
}
