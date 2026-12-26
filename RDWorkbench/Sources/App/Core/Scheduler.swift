// 定时任务调度器：定时收邮件 / 邮件值守 / 任务与日程到期提醒。
//
// 分层位置：Core 底座层，AppState 启动时调 start(store:)，设置页用 runNow 立即执行；通知走 Notifier。
// 维护注意：用 running 标志串行化所有任务，避免同步与值守撞库，别改成并发；
// 三个 slug（mail-sync / todo-due / mail-autopilot）是 schedules 表（ScheduleItem 定义在 Model 层）的既有值；
// 提醒去重靠 meta.todo_notified，逻辑改动要保持「同一件事只提醒一次」。

import Foundation

// MARK: - 定时任务调度器

final class Scheduler {
    static let cloudSchedules: Set<String> = ["todo-due", "mail-autopilot", "morning-brief", "evening-wrap"]
    static let shared = Scheduler()

    static let intervalChoices = [5, 10, 15, 30, 60, 120, 240]

    private var timer: Timer?
    private weak var storeRef: Store?
    private var running = false

    func start(store: Store) {
        storeRef = store
        guard timer == nil else { return }
        // 每 30 秒检查一次到期任务
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.tick() }
        }
        // 启动 15 秒后先跑一轮，避开首屏渲染
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.tick()
        }
    }

    func tick() {
        guard !running, let store = storeRef else { return }
        let now = Date()
        for s in store.schedules where s.enabled == 1 {
            if RemoteBridge.shared.isOnline && Self.cloudSchedules.contains(s.slug) { continue }
            if let last = DateUtil.parse(s.lastRun),
               now.timeIntervalSince(last) < Double(max(s.intervalMinutes, 1)) * 60 {
                continue
            }
            run(s, store: store)
        }
    }

    /// 设置页「立即执行」
    func runNow(_ id: Int64) {
        guard let store = storeRef, let s = store.schedules.first(where: { $0.id == id }) else { return }
        if RemoteBridge.shared.isOnline && Self.cloudSchedules.contains(s.slug) { return }
        run(s, store: store)
    }

    private func run(_ s: ScheduleItem, store: Store) {
        guard !running else { return }
        running = true
        let start = Date()
        Task { @MainActor in
            let result: String
            switch s.slug {
            case "mail-sync":  result = await runMailSync(store: store)
            case "todo-due":   result = runTodoDue(store: store)
            case "mail-autopilot": result = await runMailAutopilot(store: store)
            case "morning-brief", "evening-wrap":
                result = await runBriefing(slug: s.slug, store: store)
            default:           result = "未知的任务类型"
            }
            store.markScheduleRun(s.id, result: "\(result) · 耗时 \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
            running = false
        }
    }

    // MARK: 邮件定时收取

    @MainActor
    private func runMailSync(store: Store) async -> String {
        guard !store.configuredAccounts.isEmpty else { return "未配置邮箱账户，已跳过" }
        let r = await MailService.syncAll(store: store)
        await MailService.sendDueOutbox(store: store)
        if r.newMails > 0 {
            Notifier.post(title: "收到 \(r.newMails) 封新邮件",
                          body: r.errors.isEmpty
                              ? "共 \(r.accounts) 个账户完成收取，点击查看"
                              : "共 \(r.accounts) 个账户 · \(r.errors.joined(separator: "；"))",
                          route: "mail")
        }
        return "检查 \(r.accounts) 个账户 · 新邮件 \(r.newMails) 封"
            + (r.errors.isEmpty ? "" : " · 失败 \(r.errors.count) 项")
    }

    // MARK: 邮件值守（v2.0）
    //
    // 读新邮件 → 判断任务/项目相关性 → 低风险自动落库 → 其余发飞书确认。
    // 与邮件同步是两个独立定时任务：同一 tick 里同步先跑，值守晚 30 秒左右的 tick 再跑，
    // 保证读到的是刚落库的新邮件；两者都用 running 串行锁，不会并发撞库。

    @MainActor
    private func runMailAutopilot(store: Store) async -> String {
        guard MailAutopilot.enabled(store: store) else { return "值守已关闭，跳过" }
        let run = await MailAutopilot.run(store: store, trigger: "schedule")
        return run.oneLine + (run.summary.isEmpty ? "" : " · " + String(run.summary.prefix(80)))
    }

    // MARK: 晨报 / 收工（P1）
    //
    // 固定管线在 Service/Briefing/MorningBrief.swift；这里只做「到点 + 每日去重」，
    // 调度器每 10 分钟检查一次（interval 只是检查粒度），到点后当天只跑一次。
    @MainActor
    private func runBriefing(slug: String, store: Store) async -> String {
        guard let mode = BriefingMode.fromSlug(slug) else { return "未知的报告类型：\(slug)" }
        let at = MorningBrief.startText(mode)
        guard MorningBrief.shouldRun(mode, now: Date()) else {
            if !MorningBrief.allowedToday(now: Date()) {
                return "今天非工作日，跳过\(mode.displayName)（可在设置里关掉「仅工作日推送」）"
            }
            if !MorningBrief.inWorkingHours() {
                return "不在工作时段 \(MorningBrief.workWindowText)，跳过\(mode.displayName)"
            }
            return MorningBrief.alreadyRanToday(mode)
                ? "今日已生成\(mode.displayName)，跳过"
                : "未到 \(at)，跳过"
        }
        let out = await MorningBrief.run(mode: mode, store: store, trigger: "schedule")
        return "\(mode.displayName)：\(out.summary)"
    }

    // MARK: 任务 / 日程到期提醒

    @MainActor
    private func runTodoDue(store: Store) -> String {
        let today = DateUtil.today()
        let openStatus: Set<String> = ["待办", "进行中", "待评审"]

        // 逾期 + 今天到期的未完成任务（dueDate 取前 10 位做 yyyy-MM-dd 比较）
        let dueTasks = store.tasks.filter { t in
            guard openStatus.contains(t.status), t.dueDate.count >= 10 else { return false }
            return String(t.dueDate.prefix(10)) <= today
        }

        // 未来 24 小时内开始的日程
        let dayAgo = DateUtil.fmt.string(from: Date().addingTimeInterval(24 * 3600))
        let soonEvents = store.events.filter { e in
            guard e.startAt.count >= 10 else { return false }
            return e.startAt > DateUtil.now() && e.startAt <= dayAgo
        }

        // 去重：同一(任务,到期日) / (日程,开始时间) 只提醒一次
        let taskSigs = Set(dueTasks.map { "task-\($0.id)-\(String($0.dueDate.prefix(10)))" })
        let eventSigs = Set(soonEvents.map { "event-\($0.id)-\($0.startAt)" })
        let notified = Set((DB.shared.metaGet("todo_notified") ?? "").split(separator: ",").map(String.init))
        let newTaskSigs = taskSigs.subtracting(notified)
        let newEventSigs = eventSigs.subtracting(notified)
        // 去重表收敛为当前有效的集合（条目完成/删除后自动清除，重新出现会再提醒）
        DB.shared.metaSet("todo_notified", taskSigs.union(eventSigs).joined(separator: ","))

        if !newTaskSigs.isEmpty {
            let samples = dueTasks.prefix(2).map { "「\($0.title)」" }.joined(separator: "、")
            Notifier.post(title: "有 \(dueTasks.count) 个任务到期或已逾期",
                          body: dueTasks.count <= 2 ? samples : "\(samples)等 \(dueTasks.count) 个，点击打开任务看板",
                          route: "tasks")
        }
        if !newEventSigs.isEmpty {
            let samples = soonEvents.prefix(2).map { "「\($0.title)」" }.joined(separator: "、")
            Notifier.post(title: "24 小时内有 \(soonEvents.count) 个日程",
                          body: soonEvents.count <= 2 ? samples : "\(samples)等 \(soonEvents.count) 个，点击打开日历",
                          route: "calendar")
        }

        var parts: [String] = []
        parts.append("任务：逾期/今日到期 \(dueTasks.count) 个")
        parts.append("日程：24 小时内 \(soonEvents.count) 个")
        if newTaskSigs.isEmpty && newEventSigs.isEmpty && (!dueTasks.isEmpty || !soonEvents.isEmpty) {
            parts.append("(无新提醒)")
        }
        return parts.joined(separator: " · ")
    }
}
