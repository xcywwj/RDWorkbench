import SwiftUI

// 首页「本周日程」面板 —— 对齐首页视觉稿 .panel / .week 周网格：
//   · 左 60pt 时间刻度（09:00 / 14:00） + 7 列（周一起）等宽
//   · 列头：周X + 日期 + 状态点（今天用品牌色高亮，整列淡品牌底）
//   · 每列任务卡：标签 + 优先级色点 + 标题 + 负责人头像 + 进度条
//   · 当天还有日程（store.events）时，在任务卡下面补紧凑日程条，不丢原有日程展示
//   · 面板头两个分段控件：日计划 / 周计划、卡片 / 列表（都可实际切换）

enum HomeWeekPlan: String, CaseIterable, Hashable {
    case day = "日计划"
    case week = "周计划"
}

enum HomeWeekStyle: String, CaseIterable, Hashable {
    case card = "卡片"
    case list = "列表"
}

/// 本周日期计算（周一为一周第一天），首页 Hero 的「本周任务」与周网格共用同一口径。
enum HomeWeek {
    static let cal = Calendar.current
    private static let weekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    private static let mdFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M.dd"
        return f
    }()

    /// 当前周（周一 → 周日）的 7 个日期。
    static func days(_ date: Date = Date()) -> [Date] {
        let today = cal.startOfDay(for: date)
        let weekday = cal.component(.weekday, from: today)   // 1 = 周日
        let offset = (weekday + 5) % 7                        // 周一 = 0 … 周日 = 6
        let monday = cal.date(byAdding: .day, value: -offset, to: today) ?? today
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: monday) }
    }

    static func key(_ d: Date) -> String { DateUtil.dayFmt.string(from: d) }

    static func weekdayName(_ d: Date) -> String {
        weekdayNames[(cal.component(.weekday, from: d) + 5) % 7]
    }

    static func dayNumber(_ d: Date) -> Int { cal.component(.day, from: d) }

    static func mdText(_ d: Date) -> String { mdFmt.string(from: d) }

    static func rangeText(_ days: [Date]) -> String {
        guard let first = days.first, let last = days.last else { return "" }
        return "\(mdFmt.string(from: first)) – \(mdFmt.string(from: last))"
    }

    static func isToday(_ d: Date) -> Bool { cal.isDateInToday(d) }

    static func isSameDay(_ a: Date, _ b: Date) -> Bool { cal.isDate(a, inSameDayAs: b) }
}

// MARK: - 面板

struct HomeWeekPanel: View {
    let tasks: [TaskItem]
    let events: [EventItem]
    let onOpenAll: () -> Void
    let onOpenTasks: () -> Void
    /// 点任务卡：直接打开这条任务的详情（不再只是跳到看板）
    let onOpenTask: (TaskItem) -> Void
    /// 点「还有 N 条 →」：打开这一天筛选后的任务列表
    let onOpenDay: (String) -> Void

    @State private var plan: HomeWeekPlan = .week
    @State private var style: HomeWeekStyle = .card
    @State private var dayCursor: Date?

    private var weekDays: [Date] { HomeWeek.days() }

    private var selectedDay: Date {
        if let dayCursor { return dayCursor }
        return weekDays.first(where: { HomeWeek.isToday($0) }) ?? weekDays.first ?? Date()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Group {
                switch plan {
                case .day:
                    dayPlanView
                case .week:
                    if style == .card { weekGridView } else { weekListView }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3Glass()
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("本周日程")
                    .font(V3Font.h2)
                    .foregroundStyle(V3Color.text)
                Text(HomeWeek.rangeText(weekDays))
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                V3SegmentedControl(options: HomeWeekPlan.allCases, selection: $plan) { $0.rawValue }
                V3SegmentedControl(options: HomeWeekStyle.allCases, selection: $style) { $0.rawValue }
                V3LinkButton("查看全部 →", action: onOpenAll)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
    }

    // MARK: 数据

    private func tasks(on key: String) -> [TaskItem] {
        tasks.filter { $0.dueDate == key }.sorted { lhs, rhs in
            let lp = priorityRank(lhs.priority), rp = priorityRank(rhs.priority)
            if lp != rp { return lp < rp }
            if lhs.sort != rhs.sort { return lhs.sort < rhs.sort }
            return lhs.id < rhs.id
        }
    }

    private func events(on key: String) -> [EventItem] {
        events.filter { $0.startAt.hasPrefix(key) }.sorted { $0.startAt < $1.startAt }
    }

    private func priorityRank(_ p: String) -> Int {
        switch p {
        case "高": return 0
        case "中": return 1
        default: return 2
        }
    }

    private func dayStateDot(_ dayTasks: [TaskItem], _ dayEvents: [EventItem]) -> Color {
        if dayTasks.isEmpty && dayEvents.isEmpty { return V3Color.line }
        let hasOpenTask = dayTasks.contains { TaskStatus.open.contains($0.status) }
        if !dayTasks.isEmpty && !hasOpenTask && dayEvents.isEmpty { return V3Color.success }
        return V3Color.warning
    }

    // MARK: 周计划 · 卡片（7 列周网格）

    private var weekGridView: some View {
        HStack(alignment: .top, spacing: 0) {
            weekTimeRail
            ForEach(Array(weekDays.enumerated()), id: \.element) { index, day in
                weekColumn(day, isLast: index == weekDays.count - 1)
            }
        }
        .frame(minHeight: 340, alignment: .top)
    }

    private var weekTimeRail: some View {
        VStack(alignment: .leading, spacing: 64) {
            Text("09:00")
            Text("14:00")
        }
        .font(V3Font.num(11))
        .foregroundStyle(V3Color.text3)
        .padding(.top, 44)
        .padding(.leading, 10)
        .frame(width: 60, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.22))
        .overlay(alignment: .trailing) {
            Rectangle().fill(V3Color.line).frame(width: 1)
        }
    }

    private func weekColumn(_ day: Date, isLast: Bool) -> some View {
        let key = HomeWeek.key(day)
        let dayTasks = tasks(on: key)
        let dayEvents = events(on: key)
        let today = HomeWeek.isToday(day)

        return VStack(alignment: .leading, spacing: 8) {
            weekHead(day, dayTasks: dayTasks, dayEvents: dayEvents)

            if dayTasks.isEmpty && dayEvents.isEmpty {
                Text("暂无安排")
                    .font(.system(size: 11))
                    .foregroundStyle(V3Color.text3.opacity(0.72))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
            } else {
                // 设计稿单日只放 1–2 张卡（340pt 节奏）；任务多时只展示前 2 条 + 「还有 N 条 →」，
                // 避免真实数据把首屏撑成一面任务墙（列表视图仍可看全）。
                let visibleTasks = Array(dayTasks.prefix(2))
                ForEach(visibleTasks) { task in
                    HomeTaskCard(task: task, onTap: { onOpenTask(task) })
                }
                if dayTasks.count > visibleTasks.count {
                    Button { onOpenDay(key) } label: {
                        Text("还有 \(dayTasks.count - visibleTasks.count) 条 →")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(V3Color.brand)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
                if !dayEvents.isEmpty {
                    ForEach(dayEvents.prefix(2)) { ev in
                        HomeEventChip(event: ev)
                    }
                    if dayEvents.count > 2 {
                        Text("+\(dayEvents.count - 2) 项日程")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(V3Color.text3)
                    }
                }
            }

            Spacer(minLength: 0)

            HomeDashedLine(color: V3Color.line.opacity(0.5))
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(today ? V3Color.brand.opacity(0.055) : Color.clear)
        .overlay(alignment: .trailing) {
            if !isLast {
                Rectangle().fill(V3Color.line).frame(width: 1)
            }
        }
    }

    private func weekHead(_ day: Date, dayTasks: [TaskItem], dayEvents: [EventItem]) -> some View {
        let today = HomeWeek.isToday(day)
        return HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(HomeWeek.weekdayName(day))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(today ? V3Color.brand : V3Color.text2)
                Text("\(HomeWeek.dayNumber(day))")
                    .font(V3Font.num(13, .bold))
                    .foregroundStyle(today ? V3Color.brand : V3Color.text)
            }
            Spacer(minLength: 0)
            Circle()
                .fill(dayStateDot(dayTasks, dayEvents))
                .frame(width: 6, height: 6)
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) {
            HomeDashedLine(color: V3Color.line)
        }
        .padding(.bottom, 2)
    }

    // MARK: 周计划 · 列表

    private var weekListView: some View {
        let presentDays = weekDays.filter {
            !tasks(on: HomeWeek.key($0)).isEmpty || !events(on: HomeWeek.key($0)).isEmpty
        }
        return VStack(alignment: .leading, spacing: 0) {
            if presentDays.isEmpty {
                V3EmptyHint(text: "本周暂无安排", detail: "给任务设上截止日期，就会出现在这里")
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
            } else {
                ForEach(presentDays, id: \.self) { day in
                    weekListDay(day)
                }
                .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 340, alignment: .topLeading)
    }

    private func weekListDay(_ day: Date) -> some View {
        let key = HomeWeek.key(day)
        let dayTasks = tasks(on: key)
        let dayEvents = events(on: key)
        let today = HomeWeek.isToday(day)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(HomeWeek.weekdayName(day))
                    .font(V3Font.captionStrong)
                    .foregroundStyle(today ? V3Color.brand : V3Color.text2)
                Text(HomeWeek.mdText(day))
                    .font(V3Font.num(11))
                    .foregroundStyle(today ? V3Color.brand : V3Color.text3)
                if today {
                    Text("今天")
                        .font(V3Font.tag)
                        .foregroundStyle(V3Color.brand)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(V3Color.brandSoft, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                Spacer(minLength: 8)
                Text("\(dayTasks.count) 项任务" + (dayEvents.isEmpty ? "" : " · \(dayEvents.count) 项日程"))
                    .font(.system(size: 11))
                    .foregroundStyle(V3Color.text3)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 4)

            ForEach(dayTasks) { task in
                HStack(spacing: 10) {
                    Circle()
                        .fill(HomeTaskCard.priorityColor(for: task))
                        .frame(width: 6, height: 6)
                    Text(task.title)
                        .font(V3Font.labelStrong)
                        .foregroundStyle(V3Color.text)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    HomeTaskCard.tag(for: task)
                    Text(HomeTaskCard.ownerLabel(task))
                        .font(.system(size: 11))
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                        .frame(width: 56, alignment: .leading)
                    Text("\(HomeTaskCard.progress(for: task))%")
                        .font(V3Font.num(11))
                        .foregroundStyle(V3Color.text3)
                        .frame(width: 34, alignment: .trailing)
                    V3ProgressBar(value: Double(HomeTaskCard.progress(for: task)) / 100.0)
                        .frame(width: 80)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture { onOpenTask(task) }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(V3Color.line).frame(height: 1).padding(.leading, 20)
                }
            }

            ForEach(dayEvents) { ev in
                HStack(spacing: 8) {
                    Text(HomeEventChip.timeText(ev.startAt))
                        .font(V3Font.num(11))
                        .foregroundStyle(V3Color.text3)
                        .frame(width: 40, alignment: .leading)
                    V3Tag(ev.type, tone: .brand)
                    Text(ev.title)
                        .font(V3Font.label)
                        .foregroundStyle(V3Color.text)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if !ev.place.isEmpty {
                        Text(ev.place)
                            .font(.system(size: 11))
                            .foregroundStyle(V3Color.text3)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 7)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(V3Color.line).frame(height: 1).padding(.leading, 20)
                }
            }
        }
    }

    // MARK: 日计划 · 单日视图

    private var dayPlanView: some View {
        let day = selectedDay
        let key = HomeWeek.key(day)
        let dayTasks = tasks(on: key)
        let dayEvents = events(on: key)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                ForEach(weekDays, id: \.self) { d in
                    dayTab(d)
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("任务", count: dayTasks.count)
                    if dayTasks.isEmpty {
                        V3EmptyHint(text: "这一天没有任务")
                    } else if style == .card {
                        LazyVGrid(columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ], alignment: .leading, spacing: 10) {
                            ForEach(dayTasks) { task in
                                HomeTaskCard(task: task, onTap: { onOpenTask(task) })
                            }
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(dayTasks) { task in dayTaskRow(task) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("日程", count: dayEvents.count)
                    if dayEvents.isEmpty {
                        V3EmptyHint(text: "这一天没有日程")
                    } else {
                        VStack(spacing: 6) {
                            ForEach(dayEvents) { ev in dayEventCard(ev) }
                        }
                    }
                }
                .frame(width: 320, alignment: .leading)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, minHeight: 340, alignment: .topLeading)
    }

    private func dayTab(_ d: Date) -> some View {
        let selected = HomeWeek.isSameDay(d, selectedDay)
        let today = HomeWeek.isToday(d)
        return Button {
            dayCursor = d
        } label: {
            HStack(spacing: 5) {
                Text(HomeWeek.weekdayName(d)).font(V3Font.captionStrong)
                Text("\(HomeWeek.dayNumber(d))").font(V3Font.num(11))
                if today {
                    Circle()
                        .fill(selected ? Color.white : V3Color.warning)
                        .frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(selected ? Color.white : V3Color.text2)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? V3Color.brand : Color.white.opacity(0.55))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.clear : V3Color.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionLabel(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(V3Font.captionStrong)
                .foregroundStyle(V3Color.text2)
            Text("\(count)")
                .font(V3Font.num(11))
                .foregroundStyle(V3Color.text3)
        }
    }

    private func dayTaskRow(_ task: TaskItem) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(HomeTaskCard.priorityColor(for: task))
                .frame(width: 6, height: 6)
            Text(task.title)
                .font(V3Font.labelStrong)
                .foregroundStyle(V3Color.text)
                .lineLimit(2)
            Spacer(minLength: 8)
            HomeTaskCard.tag(for: task)
            Text(HomeTaskCard.ownerLabel(task))
                .font(.system(size: 10))
                .foregroundStyle(V3Color.text3)
                .lineLimit(1)
            Text("\(HomeTaskCard.progress(for: task))%")
                .font(V3Font.num(10))
                .foregroundStyle(V3Color.text3)
                .frame(width: 32, alignment: .trailing)
            V3ProgressBar(value: Double(HomeTaskCard.progress(for: task)) / 100.0)
                .frame(width: 70)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { onOpenTask(task) }
        .overlay(alignment: .bottom) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
    }

    private func dayEventCard(_ ev: EventItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(HomeEventChip.timeText(ev.startAt))
                .font(V3Font.num(11))
                .foregroundStyle(V3Color.text3)
                .frame(width: 38, alignment: .leading)
                .padding(.top, 1)
            Circle()
                .fill(HomeEventChip.tint(for: ev.type))
                .frame(width: 6, height: 6)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(ev.title)
                    .font(V3Font.labelStrong)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !ev.place.isEmpty {
                    Text(ev.place)
                        .font(.system(size: 11))
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            V3Tag(ev.type, tone: .brand)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.60), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1)
        }
    }
}

// MARK: - 任务卡（周网格 / 日计划共用）

struct HomeTaskCard: View {
    let task: TaskItem
    var onTap: (() -> Void)? = nil

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Self.tag(for: task)

            HStack(alignment: .top, spacing: 6) {
                Circle()
                    .fill(Self.priorityColor(for: task))
                    .frame(width: 6, height: 6)
                    .padding(.top, 5)
                Text(task.title)
                    .font(V3Font.labelStrong)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if task.dueDate == DateUtil.today() {
                Text("今天 · 待排期")
                    .font(V3Font.num(10))
                    .foregroundStyle(V3Color.text3)
            }

            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Text(Self.avatarChar(task))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Self.avatarColor(task), in: Circle())
                    Text(Self.ownerLabel(task))
                        .font(.system(size: 10))
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(Self.progress(for: task))%")
                    .font(V3Font.num(10))
                    .foregroundStyle(V3Color.text3)
            }
            .padding(.top, 2)

            V3ProgressBar(value: Double(Self.progress(for: task)) / 100.0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 9)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3SolidCard(radius: V3Metric.cardRadius)
        .overlay {
            if hovering {
                RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                    .strokeBorder(V3Color.brand.opacity(0.28), lineWidth: 1)
            }
        }
        .shadow(color: hovering ? V3Color.shadow : .clear, radius: 10, x: 0, y: 4)
        .offset(y: hovering ? -2 : 0)
        .contentShape(RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture { onTap?() }
        .help(task.title)
        .animation(.easeOut(duration: 0.14), value: hovering)
    }

    // MARK: 任务 → 展示字段

    static func tag(for task: TaskItem) -> V3Tag {
        switch task.status {
        case "已完成":
            return V3Tag("已完成", tone: .done)
        case "进行中":
            return task.priority == "高" ? V3Tag("高优 · 进行中", tone: .high) : V3Tag("进行中", tone: .doing)
        case "待评审":
            return V3Tag("待评审", tone: .todo)
        case "待办":
            return task.priority == "高" ? V3Tag("高优 · 待办", tone: .high) : V3Tag("待办", tone: .todo)
        case "延后处理":
            return V3Tag("延后处理", tone: .neutral)
        case "废弃任务":
            return V3Tag("废弃", tone: .neutral)
        default:
            return V3Tag(task.status, tone: .neutral)
        }
    }

    static func priorityColor(for task: TaskItem) -> Color {
        switch task.priority {
        case "高": return V3Color.danger
        case "中": return V3Color.warning
        default: return V3Color.textFaint
        }
    }

    /// 任务表没有 progress 字段：按状态给出展示用进度（只影响进度条与百分比文字）。
    static func progress(for task: TaskItem) -> Int {
        switch task.status {
        case "已完成": return 100
        case "待评审": return 80
        case "进行中": return 50
        default: return 0
        }
    }

    static func ownerLabel(_ task: TaskItem) -> String {
        task.assignee.isEmpty ? "未指派" : task.assignee
    }

    static func avatarChar(_ task: TaskItem) -> String {
        String(ownerLabel(task).prefix(1))
    }

    static func avatarColor(_ task: TaskItem) -> Color {
        let sum = ownerLabel(task).unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return sum % 2 == 0 ? V3Color.brandAccent : V3Color.accent
    }
}

// MARK: - 周网格里的紧凑日程条（store.events）

struct HomeEventChip: View {
    let event: EventItem

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Circle()
                .fill(Self.tint(for: event.type))
                .frame(width: 6, height: 6)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.timeText(event.startAt))
                    .font(V3Font.num(10))
                    .foregroundStyle(V3Color.text3)
                Text(event.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(V3Color.text2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.background(for: event.type), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .help(event.title)
    }

    static func timeText(_ startAt: String) -> String {
        guard startAt.count >= 16 else { return "" }
        return String(startAt.dropFirst(11).prefix(5))
    }

    static func tint(for type: String) -> Color {
        switch type {
        case "会议": return V3Color.brand
        case "评审", "交付": return V3Color.warning
        default: return V3Color.accent
        }
    }

    static func background(for type: String) -> Color {
        switch type {
        case "会议": return V3Color.brandSoft
        case "评审", "交付": return V3Color.warningBg
        default: return V3Color.accentSoft
        }
    }
}

// MARK: - 1px 虚线（CSS border-bottom: 1px dashed）

struct HomeDashedLine: View {
    var color: Color = V3Color.line

    var body: some View {
        GeometryReader { geo in
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0.5))
                p.addLine(to: CGPoint(x: geo.size.width, y: 0.5))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .frame(height: 1)
    }
}
