import SwiftUI

// 首页 v3「Atmosphere」— 对齐 ui/design/首页改版-视觉稿.html
//
// 结构（自上而下，整页滚动）：
//   ① Hero 深色横幅：眉标日期 + 主标 + 今日摘要 + 「今日研发日报 / 新建任务」+ 右侧年份锚点与迷你统计
//   ② 4 枚状态胶囊卡：今日待办 / 进行中任务 / 待审核任务 / 今日提醒
//   ③ 本周日程面板：7 列周网格（任务卡：标签 + 优先级点 + 负责人 + 进度条），可切 日计划/周计划、卡片/列表
//   ④ 下部 7:5 两栏：最近变动（无框分隔线列表）+ 待处理项目
//
// 所有数字/列表都来自 store.tasks / store.projects / store.events；动作只做导航或发通知，不改业务数据。

struct DashboardView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var app: AppState

    private var todayTasks: [TaskItem] {
        store.tasks.filter { TaskStatus.open.contains($0.status) && $0.dueDate == DateUtil.today() }
    }

    private var doingTasks: [TaskItem] {
        store.tasks.filter { $0.status == "进行中" }
    }

    private var reviewTasks: [TaskItem] {
        store.tasks.filter { $0.status == "待评审" }
    }

    private var todayEvents: [EventItem] {
        store.events.filter { $0.startAt.hasPrefix(DateUtil.today()) }
    }

    private var pendingProjects: [Project] {
        store.projects.filter { $0.status == "进行中" || $0.status == "待评审" }
    }

    /// 「先做这几件」：逾期未完成 / 高优待办 / 等我评审里挑最该先动手的 3 条。
    /// 与「今日到期」口径分开（后者仍是 dueDate == 今天）。
    private var focusTasks: [TaskItem] {
        let today = DateUtil.today()
        let open = store.tasks.filter { TaskStatus.open.contains($0.status) }
        func rank(_ t: TaskItem) -> Int {
            if !t.dueDate.isEmpty && t.dueDate < today { return 0 }
            if !t.dueDate.isEmpty && t.dueDate == today { return 1 }
            if t.priority == "高" { return 2 }
            if t.status == "待评审" { return 3 }
            return 9
        }
        let picked = open.filter { rank($0) < 9 }
        return Array(picked.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            if ra != rb { return ra < rb }
            if a.dueDate != b.dueDate { return a.dueDate < b.dueDate }
            return a.id < b.id
        }.prefix(3))
    }

    /// 本周任务 = 截止日期落在本周（周一…周日）的任务，与周网格里出现的卡片同一口径。
    private var weekTaskCount: Int {
        let keys = Set(HomeWeek.days().map { HomeWeek.key($0) })
        return store.tasks.filter { keys.contains($0.dueDate) }.count
    }

    var body: some View {
        V3Page(scroll: true) {
            HomeHeroBanner(
                todayTaskCount: todayTasks.count,
                reviewCount: reviewTasks.count,
                weekTaskCount: weekTaskCount,
                pendingProjectCount: pendingProjects.count,
                onReport: { app.requestedModule = .reports },
                onNewTask: {
                    app.requestedModule = .tasks
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        NotificationCenter.default.post(name: .wbNewTask, object: nil)
                    }
                }
            )

            HomeStatusRow(
                todayCount: todayTasks.count,
                doingCount: doingTasks.count,
                reviewCount: reviewTasks.count,
                reminderCount: todayEvents.count
            )

            if !focusTasks.isEmpty {
                HomeFocusPanel(
                    tasks: focusTasks,
                    projects: store.projects,
                    onOpenTask: { task in
                        app.requestedModule = .tasks
                        app.pendingOpenTaskId = task.id
                    },
                    onOpenAll: { app.requestedModule = .tasks }
                )
            }

            HomeWeekPanel(
                tasks: store.tasks,
                events: store.events,
                onOpenAll: { app.requestedModule = .calendar },
                onOpenTasks: { app.requestedModule = .tasks },
                onOpenTask: { task in
                    app.requestedModule = .tasks
                    app.pendingOpenTaskId = task.id
                },
                onOpenDay: { key in
                    app.pendingTaskDate = key
                    app.requestedModule = .tasks
                }
            )

            HomeLowerPanels(
                tasks: store.tasks,
                projects: store.projects,
                onOpenTasks: { app.requestedModule = .tasks }
            )
        }
    }
}

// MARK: - 先做这几件

private struct HomeFocusPanel: View {
    let tasks: [TaskItem]
    let projects: [Project]
    let onOpenTask: (TaskItem) -> Void
    let onOpenAll: () -> Void

    private func projectName(_ id: Int64) -> String {
        projects.first { $0.id == id }?.name ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("先做这几件")
                    .font(V3Font.h3)
                    .foregroundStyle(V3Color.text)
                Text("逾期 / 高优 / 等我评审")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                Spacer(minLength: 8)
                V3LinkButton("全部 →", action: onOpenAll)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .overlay(alignment: .bottom) {
                Rectangle().fill(V3Color.line).frame(height: 1)
            }

            ForEach(Array(tasks.enumerated()), id: \.element.id) { idx, task in
                Button { onOpenTask(task) } label: {
                    HStack(spacing: 10) {
                        V3Tag.priority(task.priority)
                        Text(task.title)
                            .font(V3Font.labelStrong)
                            .foregroundStyle(V3Color.text)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if !projectName(task.projectId).isEmpty {
                            Text(projectName(task.projectId))
                                .font(V3Font.caption)
                                .foregroundStyle(V3Color.text3)
                                .lineLimit(1)
                        }
                        Text(task.assignee.isEmpty ? "未指派" : task.assignee)
                            .font(.system(size: 11))
                            .foregroundStyle(V3Color.text3)
                            .lineLimit(1)
                            .frame(width: 60, alignment: .leading)
                        if !task.dueDate.isEmpty {
                            Text(task.dueDate)
                                .font(V3Font.num(10, .medium))
                                .foregroundStyle(V3Color.text3)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .bottom) {
                    if idx < tasks.count - 1 {
                        Rectangle().fill(V3Color.line).frame(height: 1).padding(.leading, 20)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3Glass()
    }
}

// MARK: - Hero

private struct HomeHeroBanner: View {
    let todayTaskCount: Int
    let reviewCount: Int
    let weekTaskCount: Int
    let pendingProjectCount: Int
    let onReport: () -> Void
    let onNewTask: () -> Void

    private static let weekdayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE"
        return f
    }()
    private static let mdFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM.dd"
        return f
    }()
    private static let cnDateFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy 年 M 月 d 日 EEEE"
        return f
    }()

    private var now: Date { Date() }

    private var eyebrowText: String {
        "\(Self.weekdayFmt.string(from: now).uppercased()) · \(Self.mdFmt.string(from: now))"
    }

    private var subText: String {
        "\(Self.cnDateFmt.string(from: now)) · 今天有 \(todayTaskCount) 项待办，\(reviewCount) 项待审核"
    }

    private var yearText: String {
        String(Calendar.current.component(.year, from: now))
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Capsule()
                        .fill(V3Color.brandAccent)
                        .frame(width: 16, height: 2)
                    Text(eyebrowText)
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.54)
                        .foregroundStyle(V3Color.brandAccent)
                }
                .padding(.bottom, 10)

                Text("今天，把重要的事做完")
                    .font(V3Font.h1)
                    .tracking(-0.6)
                    .foregroundStyle(V3Color.heroText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(subText)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.heroMuted)
                    .padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    HomeHeroGhostButton(title: "今日研发日报", action: onReport)
                    V3Button("新建任务", systemName: "plus", kind: .primary, action: onNewTask)
                }
                .padding(.top, 18)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    Text(yearText)
                        .font(V3Font.anchor)
                        .tracking(-4)
                        .foregroundStyle(V3Color.heroText.opacity(0.96))
                        .lineLimit(1)
                        .fixedSize()

                    Text("WORK YEAR")
                        .font(V3Font.caption)
                        .tracking(2.16)
                        .foregroundStyle(V3Color.heroMuted)
                        .fixedSize()
                        .rotationEffect(.degrees(90))
                        .frame(width: 14, height: 78)
                }

                HStack(spacing: 18) {
                    miniStat(value: weekTaskCount, label: "本周任务")
                    miniStat(value: pendingProjectCount, label: "待处理项目")
                }
                .padding(.top, 12)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, minHeight: 148, alignment: .leading)
        .background {
            ZStack {
                V3Color.heroBG
                HomeHeroBackdrop()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: V3Metric.panelRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: V3Metric.panelRadius, style: .continuous)
                .strokeBorder(V3Color.heroText.opacity(0.07), lineWidth: 1)
        }
        .shadow(color: V3Color.shadow, radius: 18, x: 0, y: 12)
    }

    private func miniStat(value: Int, label: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text("\(value)")
                .font(V3Font.num(18, .semibold))
                .foregroundStyle(V3Color.heroText)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(V3Color.heroMuted)
        }
    }
}

/// Hero 背景：两团径向光斑 + 32pt 网格（从左 30% 处渐显，对应 CSS hero-grid 的 mask）。
private struct HomeHeroBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                RadialGradient(colors: [V3Color.brandAccent.opacity(0.42), .clear],
                               center: .center, startRadius: 0, endRadius: 230)
                    .frame(width: 460, height: 460)
                    .position(x: geo.size.width + 40 - 230, y: -190 + 230)

                RadialGradient(colors: [V3Color.brandAccent.opacity(0.24), .clear],
                               center: .center, startRadius: 0, endRadius: 185)
                    .frame(width: 360, height: 360)
                    .position(x: geo.size.width - 360, y: geo.size.height + 80)

                HomeHeroGrid()
            }
        }
        .allowsHitTesting(false)
    }
}

private struct HomeHeroGrid: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            let step: CGFloat = 32
            var x: CGFloat = 0
            while x <= size.width {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                x += step
            }
            var y: CGFloat = 0
            while y <= size.height {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                y += step
            }
            context.stroke(path, with: .color(V3Color.heroText.opacity(0.05)), lineWidth: 1)
        }
        .opacity(0.42)
        .mask {
            LinearGradient(stops: [
                .init(color: .clear, location: 0.30),
                .init(color: .black, location: 1.0)
            ], startPoint: .leading, endPoint: .trailing)
        }
    }
}

/// Hero 上的浅色幽灵按钮（对应 CSS .btn-ghost-light）。
private struct HomeHeroGhostButton: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(V3Color.heroText)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: V3Metric.controlHeight)
                .background {
                    RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .fill(hovering ? V3Color.heroText.opacity(0.10) : .clear)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .strokeBorder(V3Color.heroLine, lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

// MARK: - 状态胶囊条

private struct HomeStatusRow: View {
    let todayCount: Int
    let doingCount: Int
    let reviewCount: Int
    let reminderCount: Int

    var body: some View {
        HStack(spacing: 14) {
            HomeStatusPill(icon: "checkmark.circle", tone: .warning,
                           value: todayCount, title: "今日待办", caption: "今天要处理的事")
            HomeStatusPill(icon: "clock", tone: .info,
                           value: doingCount, title: "进行中任务", caption: "正在推进的任务")
            HomeStatusPill(icon: "exclamationmark.triangle", tone: .danger,
                           value: reviewCount, title: "待审核任务", caption: "需要你确认")
            HomeStatusPill(icon: "bell", tone: .success,
                           value: reminderCount, title: "今日提醒",
                           caption: reminderCount == 0 ? "今天没有提醒" : "今天的日程提醒")
        }
    }
}

private struct HomeStatusPill: View {
    enum Tone { case warning, info, danger, success }

    let icon: String
    let tone: Tone
    let value: Int
    let title: String
    let caption: String

    @State private var hovering = false

    private var tint: Color {
        switch tone {
        case .warning: return V3Color.warning
        case .info: return V3Color.info
        case .danger: return V3Color.danger
        case .success: return V3Color.success
        }
    }

    private var soft: Color {
        switch tone {
        case .warning: return V3Color.warningBg
        case .info: return V3Color.infoBg
        case .danger: return V3Color.dangerBg
        case .success: return V3Color.successBg
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(soft, in: Circle())

            Text("\(value)")
                .font(V3Font.num(18, .bold))
                .foregroundStyle(V3Color.text)
                .lineLimit(1)
                .fixedSize()

            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.white.opacity(0.62))
            }
        }
        .clipShape(Capsule())
        .overlay {
            Capsule().strokeBorder(V3Color.borderGlass, lineWidth: 1)
        }
        .shadow(color: V3Color.shadow, radius: hovering ? 24 : 18, x: 0, y: hovering ? 16 : 12)
        .offset(y: hovering ? -2 : 0)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}
