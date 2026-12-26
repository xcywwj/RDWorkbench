import SwiftUI

// 日程日历（v3「Atmosphere」）：胶囊状态条 + 玻璃面板（左月历网格 / 右当日安排）。
// 数据来源：Store.events（本机 SQLite），按 startAt 的日期前缀匹配，全程按本地字符串存，不做时区换算。
// 维护注意：月历按设计稿以「周一」为一周起始（一~日），首尾用相邻月份补齐到 5-6 行；
//          点击日期切换 selectedDay，列表与弹窗共用同一份 selectedDay，别拆成两份状态。
//          新建 / 编辑走统一居中模态（V3EventFormSheet.swift）。

struct CalendarPageView: View {
    @EnvironmentObject var store: Store
    @State private var month: Date = Date()
    @State private var selectedDay: Date = Date()

    @State private var showForm = false
    @State private var editingEvent: EventItem? = nil

    private let cal = Calendar.current

    private var dayKey: String { DateUtil.dayFmt.string(from: selectedDay) }

    private var dayEvents: [EventItem] {
        store.events.filter { $0.startAt.hasPrefix(dayKey) }.sorted { $0.startAt < $1.startAt }
    }

    private func events(on day: Date) -> [EventItem] {
        let key = DateUtil.dayFmt.string(from: day)
        return store.events.filter { $0.startAt.hasPrefix(key) }.sorted { $0.startAt < $1.startAt }
    }

    // MARK: - 日期计算

    private struct CalDay: Identifiable {
        let date: Date
        let inMonth: Bool
        var id: String { DateUtil.dayFmt.string(from: date) }
    }

    /// 周一为一周起点；首尾补相邻月份的日期，行数取 5-6 行（与视觉稿一致）。
    private var gridDays: [CalDay] {
        let comps = cal.dateComponents([.year, .month], from: month)
        guard let first = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: first) else { return [] }
        let weekday = cal.component(.weekday, from: first)   // 1=周日 … 7=周六
        let leading = (weekday + 5) % 7                       // 周一起始的偏移
        let total = range.count + leading
        var rows = Int(ceil(Double(total) / 7.0))
        if rows < 5 { rows = 5 }
        if rows > 6 { rows = 6 }
        let cellCount = rows * 7
        var out: [CalDay] = []
        out.reserveCapacity(cellCount)
        for i in 0..<cellCount {
            guard let d = cal.date(byAdding: .day, value: i - leading, to: first) else { continue }
            let m = cal.component(.month, from: d)
            out.append(CalDay(date: d, inMonth: m == comps.month))
        }
        return out
    }

    private var monthNumber: Int { cal.component(.month, from: month) }

    private var monthTitle: String {
        let f = DateFormatter(); f.dateFormat = "yyyy 年 M 月"
        return f.string(from: month)
    }

    /// 当前显示月份内的日程条数（胶囊 + 右侧统计共用）。
    private var monthEventCount: Int {
        let prefix = String(DateUtil.dayFmt.string(from: month).prefix(7))
        return store.events.filter { $0.startAt.hasPrefix(prefix) }.count
    }

    private var todayPart: String {
        let now = Date()
        let day = cal.component(.day, from: now)
        return "\(day) 周\(weekdayShort(now))"
    }

    private func weekdayShort(_ d: Date) -> String {
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let idx = cal.component(.weekday, from: d) - 1
        return names[max(0, min(6, idx))]
    }

    private var sideTitle: String {
        let m = cal.component(.month, from: selectedDay)
        let d = cal.component(.day, from: selectedDay)
        return "\(m) 月 \(d) 日 星期\(weekdayShort(selectedDay))"
    }

    // MARK: - 动作

    private func shiftMonth(_ delta: Int) {
        if let m = cal.date(byAdding: .month, value: delta, to: month) {
            month = m
        }
    }

    private func goToday() {
        month = Date()
        selectedDay = Date()
    }

    private func selectDay(_ d: Date) {
        selectedDay = d
        if cal.component(.month, from: d) != cal.component(.month, from: month) {
            month = d
        }
    }

    private func openNew() {
        editingEvent = nil
        showForm = true
    }

    private func openEdit(_ e: EventItem) {
        editingEvent = e
        if let d = DateUtil.parse(e.startAt) { selectDay(d) }
        showForm = true
    }

    // MARK: - 视图

    var body: some View {
        V3Page {
            V3StatusRail {
                V3LeadPill("日程日历")
                V3Pill("\(monthNumber) 月", count: "\(monthEventCount) 条")
                V3Pill(todayPart)
                Spacer(minLength: 8)
                V3Button("今天", kind: .secondary) { goToday() }
                V3Button("新建日程", systemName: "plus", kind: .primary) { openNew() }
            }

            V3Panel(fill: true) {
                HStack(spacing: 0) {
                    calendarMain
                    Rectangle().fill(V3Color.line).frame(width: 1)
                    sideColumn
                }
                .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .overlay {
            if showForm {
                ZStack {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                        .onTapGesture { showForm = false }
                    V3EventFormModal(original: editingEvent,
                                     defaultDate: selectedDay,
                                     onSave: { e in
                                         store.saveEvent(e)
                                         if let d = DateUtil.parse(e.startAt) { selectDay(d) }
                                         showForm = false
                                     },
                                     onDelete: { e in
                                         store.deleteEvent(e.id)
                                         showForm = false
                                     },
                                     onClose: { showForm = false })
                        .padding(24)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: showForm)
    }

    // MARK: - 左：月历（CSS .cal-main / .cal-head / .cal-grid / .cal-cell / .cal-ev）

    private var calendarMain: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(monthTitle)
                    .font(V3Font.labelStrong)
                    .foregroundStyle(V3Color.text)
                Spacer(minLength: 0)
                monthNavButton("chevron.left") { shiftMonth(-1) }
                monthNavButton("chevron.right") { shiftMonth(1) }
            }
            .padding(.horizontal, 2)

            HStack(spacing: 6) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { w in
                    Text(w)
                        .font(V3Font.captionStrong)
                        .foregroundStyle(V3Color.text3)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .padding(.bottom, 2)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(gridDays) { d in
                    CalDayCell(day: d.date,
                               inMonth: d.inMonth,
                               isToday: cal.isDateInToday(d.date),
                               isSelected: cal.isDate(d.date, inSameDayAs: selectedDay),
                               items: events(on: d.date),
                               onSelect: { selectDay($0) },
                               onEdit: { openEdit($0) })
                }
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func monthNavButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(V3Color.text2)
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(V3Color.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(icon == "chevron.left" ? "上个月" : "下个月")
    }

    // MARK: - 右：当日安排（CSS .cal-side）

    private var sideColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(sideTitle)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(V3Color.text)
                .padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    if dayEvents.isEmpty {
                        V3EmptyHint(text: "这一天还没有安排", detail: "点右上角「新建日程」添加")
                            .padding(.top, 2)
                    } else {
                        ForEach(dayEvents) { e in
                            SideEventRow(event: e,
                                         meta: metaLine(e),
                                         onEdit: { openEdit(e) },
                                         onDelete: { store.deleteEvent(e.id) })
                        }
                    }

                    Text("本月共 \(monthEventCount) 条日程记录，数据来自在线服务端。")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 18)
                }
            }
        }
        .padding(16)
        .frame(width: 280, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func metaLine(_ e: EventItem) -> String {
        let time: String
        if e.startAt.count >= 16 {
            time = String(e.startAt.suffix(5))
        } else {
            time = "全天"
        }
        return [time, e.place, e.type]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

// MARK: - 月历日期格（CSS .cal-cell：76 高 / 8 圆角 / 6 padding / 白 50% / 细描边）

private struct CalDayCell: View {
    let day: Date
    let inMonth: Bool
    let isToday: Bool
    let isSelected: Bool
    let items: [EventItem]
    let onSelect: (Date) -> Void
    let onEdit: (EventItem) -> Void

    private var shownItems: [EventItem] {
        items.count > 2 ? Array(items.prefix(1)) : Array(items.prefix(2))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(Calendar.current.component(.day, from: day))")
                .font(V3Font.num(11, .semibold))
                .foregroundStyle((isToday || isSelected) ? V3Color.brand : V3Color.text)

            ForEach(shownItems) { e in
                Text(e.title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(tint(for: e).fg)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(tint(for: e).bg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { onEdit(e) }
            }
            if items.count > 2 {
                Text("+\(items.count - 2)")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(V3Color.text3)
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(height: 76)
        .clipped()
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? V3Color.brand.opacity(0.10)
                      : (isToday ? V3Color.brand.opacity(0.07) : Color.white.opacity(0.5)))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder((isToday || isSelected) ? V3Color.brand : V3Color.line, lineWidth: 1)
        }
        .opacity(inMonth ? 1 : 0.42)
        .contentShape(Rectangle())
        .onTapGesture { onSelect(day) }
    }

    private func tint(for e: EventItem) -> (fg: Color, bg: Color) {
        switch e.type {
        case "发布", "评审": return (V3Color.warning, V3Color.warningBg)
        default: return (V3Color.info, V3Color.infoBg)
        }
    }
}

// MARK: - 当日安排条目（CSS .cal-ev-item）

private struct SideEventRow: View {
    let event: EventItem
    let meta: String
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(meta)
                    .font(V3Font.num(12, .regular))
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if hovering {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(V3Color.text3)
                }
                .buttonStyle(.plain)
                .help("删除日程")
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onEdit)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("编辑") { onEdit() }
            Button("删除", role: .destructive) { onDelete() }
        }
    }
}
