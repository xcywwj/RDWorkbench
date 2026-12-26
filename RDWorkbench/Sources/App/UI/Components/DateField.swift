// 统一的日期 / 日期时间 / 时间选择控件：点开面板选，不用手输。
//
// 分层位置：UI/Components 的通用输入组件，任务截止时间、日程、面试安排等表单共用；
// 只负责「字符串 ⇄ Date」的转换与面板交互，不碰数据库。
// 维护注意：存储格式必须和库内一致（date="yyyy-MM-dd"、dateTime="yyyy-MM-dd HH:mm"、time="HH:mm"），
// 改格式会让历史数据解析失败；面板是自绘的（统一 DS 色板/圆角），--open-datepicker 是验收脚本直开开关。

import SwiftUI

/// 统一的日期 / 日期时间 / 时间选择控件（三类共用一套面板，靠 mode 决定显示哪几行）
struct WBDateField: View {
    enum Mode { case date, dateTime, time }

    @Binding var text: String
    var mode: Mode = .date
    var placeholder: String = "选择日期"
    var height: CGFloat = 32

    @State private var showPicker = false
    /// draft 是面板里的「正在编辑」值，点选才 commit 到 text；panelMonth 单独记翻月份，
    /// 翻页不该改变已选日期。
    @State private var draft = Date()
    @State private var panelMonth = Date()

    var body: some View {
        fieldRow
            .popover(isPresented: $showPicker, arrowEdge: .bottom) { pickerPanel }
            .onAppear {
                // UI 验收脚本用 --open-datepicker 直接弹面板截图，正常运行时不会命中
                if CommandLine.arguments.contains("--open-datepicker") { open() }
            }
    }

    private var fieldRow: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 7) {
                    Image(systemName: iconName)
                        .font(.system(size: 11))
                        .foregroundStyle(text.isEmpty ? DSColor.textMuted : DSColor.primary)
                    Text(text.isEmpty ? placeholder : text)
                        .font(DSFont.body)
                        .foregroundStyle(text.isEmpty ? DSColor.textTertiary : DSColor.text)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(DSColor.textMuted)
                }
                .padding(.horizontal, 11)
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).fill(DSColor.surfaceAlt))
                .overlay(
                    RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                        .stroke(DSColor.border, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(DSColor.textMuted)
                }
                .buttonStyle(.plain)
                .help("清空")
            }
        }
    }

    private var iconName: String {
        switch mode {
        case .date: return "calendar"
        case .dateTime: return "calendar.badge.clock"
        case .time: return "clock"
        }
    }

    // MARK: - 自绘选择面板（对齐软件设计规范：DS 色板 / 细描边 / 主色选中）

    private var pickerPanel: some View {
        VStack(spacing: 0) {
            if mode != .time {
                monthNavigator
                weekdayHeader
                dayGrid
            }
            if mode == .dateTime || mode == .time { timeSelector }
            Divider().overlay(DSColor.divider)
            footerBar
        }
        .frame(width: 268)
        .background(DSColor.surface)
    }

    private var monthNavigator: some View {
        HStack(spacing: 6) {
            Text(monthTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DSColor.text)
            Spacer(minLength: 0)
            navButton("chevron.left") { shiftMonth(-1) }
            navButton("chevron.right") { shiftMonth(1) }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func navButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(DSColor.textSecondary)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DSColor.surfaceAlt)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(DSColor.borderSoft, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) { w in
                Text(w)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(w == "日" || w == "六"
                                     ? DSColor.dangerText.opacity(0.7)
                                     : DSColor.textTertiary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private var dayGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
            ForEach(Array(gridDays.enumerated()), id: \.offset) { _, d in
                if let d {
                    dayCell(d)
                } else {
                    Color.clear.frame(height: 28)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func dayCell(_ d: Date) -> some View {
        let cal = Calendar.current
        let selected = cal.isDate(d, inSameDayAs: draft)
        let isToday = cal.isDateInToday(d)
        let weekend = cal.component(.weekday, from: d) == 1 || cal.component(.weekday, from: d) == 7
        return Button {
            // 选日期只换年月日，保留 draft 里的时分：dateTime 模式下先选时间再选日期不会把时间重置
            let h = cal.component(.hour, from: draft)
            let mi = cal.component(.minute, from: draft)
            draft = cal.date(bySettingHour: h, minute: mi, second: 0, of: d) ?? d
            commit()
        } label: {
            Text("\(cal.component(.day, from: d))")
                .font(.system(size: 12, weight: selected || isToday ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white
                                 : (isToday ? DSColor.primary
                                    : (weekend ? DSColor.dangerText.opacity(0.8) : DSColor.textSecondary)))
                .frame(width: 28, height: 28)
                .background(
                    Group {
                        if selected {
                            Circle().fill(DSColor.primary)
                        } else if isToday {
                            Circle().stroke(DSColor.primary.opacity(0.45), lineWidth: 1)
                        }
                    }
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private var timeSelector: some View {
        HStack(spacing: 7) {
            Text("时间")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textSecondary)
            hourPicker
            Text(":")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DSColor.textTertiary)
            minutePicker
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, mode == .time ? 16 : 0)
        .padding(.bottom, mode == .time ? 0 : 10)
    }

    private var hourPicker: some View {
        Picker("", selection: Binding(
            get: { Calendar.current.component(.hour, from: draft) },
            set: { h in
                draft = Calendar.current.date(bySettingHour: h,
                                              minute: Calendar.current.component(.minute, from: draft),
                                              second: 0, of: draft) ?? draft
                commit()
            }
        )) {
            ForEach(0..<24, id: \.self) { h in
                Text(String(format: "%02d", h)).tag(h)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: 64)
    }

    private var minutePicker: some View {
        Picker("", selection: Binding(
            get: { Calendar.current.component(.minute, from: draft) },
            set: { m in
                draft = Calendar.current.date(bySettingHour: Calendar.current.component(.hour, from: draft),
                                              minute: m, second: 0, of: draft) ?? draft
                commit()
            }
        )) {
            ForEach(0..<60, id: \.self) { m in
                Text(String(format: "%02d", m)).tag(m)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: 64)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button(mode == .time ? "现在" : "今天") {
                draft = Date()
                commit()
            }
            .buttonStyle(DSSecondaryButtonStyle(height: 28))
            if !text.isEmpty {
                Button("清除") {
                    text = ""
                    showPicker = false
                }
                .buttonStyle(DSSecondaryButtonStyle(height: 28))
            }
            Spacer(minLength: 0)
            Button("完成") { showPicker = false }
                .buttonStyle(DSPrimaryButtonStyle(height: 28))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(DSColor.surfaceAlt)
    }

    // MARK: - 日历数据

    private var monthTitle: String {
        let c = Calendar.current.dateComponents([.year, .month], from: panelMonth)
        return "\(c.year ?? 0) 年 \(c.month ?? 1) 月"
    }

    /// 月的第一天可能不是周日，前面补 nil 让网格对齐星期表头
    private var gridDays: [Date?] {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month], from: panelMonth)
        guard let first = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: first) else { return [] }
        var arr: [Date?] = Array(repeating: nil, count: cal.component(.weekday, from: first) - 1)
        for d in 0..<range.count { arr.append(cal.date(byAdding: .day, value: d, to: first)) }
        while arr.count % 7 != 0 { arr.append(nil) }
        return arr
    }

    private func shiftMonth(_ delta: Int) {
        panelMonth = Calendar.current.date(byAdding: .month, value: delta, to: panelMonth) ?? panelMonth
    }

    private func open() {
        let base = parse(text) ?? Date()
        draft = base
        panelMonth = base
        showPicker = true
    }

    private func commit() {
        text = format(draft)
    }

    private func format(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        switch mode {
        case .date: f.dateFormat = "yyyy-MM-dd"
        case .dateTime: f.dateFormat = "yyyy-MM-dd HH:mm"
        case .time: f.dateFormat = "HH:mm"
        }
        return f.string(from: d)
    }

    /// 解析做多格式容错：老数据/用户手输可能是 "yyyy-M-d" 或 "yyyy/MM/dd"，
    /// 按「严格格式优先」的顺序试，都失败就返回 nil（打开面板时回退到今天）。
    private func parse(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let fmts: [String]
        switch mode {
        case .date: fmts = ["yyyy-MM-dd", "yyyy-M-d", "yyyy/MM/dd"]
        case .dateTime: fmts = ["yyyy-MM-dd HH:mm", "yyyy-M-d HH:mm", "yyyy-MM-dd HH:mm:ss"]
        case .time: fmts = ["HH:mm", "H:mm"]
        }
        for fmt in fmts {
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = fmt
            if let d = f.date(from: t) { return d }
        }
        return nil
    }
}
