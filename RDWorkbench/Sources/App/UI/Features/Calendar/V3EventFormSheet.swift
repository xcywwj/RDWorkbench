import SwiftUI

// 日程新建 / 编辑的居中模态表单（设计稿「新增/编辑触发」：620 宽 / 18 圆角 / 玻璃阴影 / 两列字段）。
// 由 CalendarPageView 以遮罩浮层方式呈现；支持 X、遮罩、Esc 关闭。
// 维护注意：EventItem.startAt / endAt 仍存本地字符串 `yyyy-MM-dd HH:mm`，与旧表单口径一致。

struct V3EventFormModal: View {
    let original: EventItem?
    let defaultDate: Date
    let onSave: (EventItem) -> Void
    let onDelete: (EventItem) -> Void
    let onClose: () -> Void

    @State private var title: String
    @State private var dateText: String
    @State private var timeText: String
    @State private var type: String
    @State private var place: String
    @State private var note: String
    @State private var durationText: String
    @State private var validation = ""

    private let types = ["会议", "评审", "发布", "1on1", "其他"]

    init(original: EventItem?,
         defaultDate: Date,
         onSave: @escaping (EventItem) -> Void,
         onDelete: @escaping (EventItem) -> Void,
         onClose: @escaping () -> Void) {
        self.original = original
        self.defaultDate = defaultDate
        self.onSave = onSave
        self.onDelete = onDelete
        self.onClose = onClose

        let dateInit: String
        let timeInit: String
        if let e = original, !e.startAt.isEmpty {
            dateInit = String(e.startAt.prefix(10))
            timeInit = e.startAt.count >= 16 ? String(e.startAt.suffix(5)) : "10:00"
        } else {
            dateInit = DateUtil.dayFmt.string(from: defaultDate)
            timeInit = "10:00"
        }
        var hours = 1.0
        if let e = original, let s = DateUtil.parse(e.startAt), let en = DateUtil.parse(e.endAt), en > s {
            hours = en.timeIntervalSince(s) / 3600
        }
        let hoursText = hours == floor(hours) ? String(Int(hours)) : String(format: "%.1f", hours)
        let typeInit = (original?.type).flatMap { $0.isEmpty ? nil : $0 } ?? "会议"

        _title = State(initialValue: original?.title ?? "")
        _dateText = State(initialValue: dateInit)
        _timeText = State(initialValue: timeInit)
        _type = State(initialValue: typeInit)
        _place = State(initialValue: original?.place ?? "")
        _note = State(initialValue: original?.note ?? "")
        _durationText = State(initialValue: hoursText)
    }

    private var isEditing: Bool { original != nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(V3Color.line).frame(height: 1)

            ScrollView(showsIndicators: false) {
                formBody
            }
            .frame(maxHeight: 520)

            Rectangle().fill(V3Color.line).frame(height: 1)
            footer
        }
        .frame(width: 620)
        .v3Glass(radius: 18)
        .shadow(color: V3Color.shadowFloat, radius: 30, x: 0, y: 18)
        .onExitCommand { onClose() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(isEditing ? "编辑日程" : "新建日程")
                    .font(V3Font.h3)
                    .foregroundStyle(V3Color.text)
                Text(isEditing ? "修改后会同步到月历与当日安排" : "填写日程信息，保存后写入月历与当日安排")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
            }
            Spacer(minLength: 0)
            Button { onClose() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(V3Color.text3)
                    .frame(width: 26, height: 26)
                    .background(V3Color.neutralBg, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("关闭")
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var formBody: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 14) {
            GridRow {
                modalField("标题") {
                    TextField("例如：本周任务复盘", text: $title)
                        .textFieldStyle(.plain)
                        .font(V3Font.label)
                        .foregroundStyle(V3Color.text)
                        .modifier(EventInputBox())
                }
                .gridCellColumns(2)
            }
            GridRow {
                modalField("日期") {
                    WBDateField(text: $dateText, mode: .date, placeholder: "选择日期", height: 34)
                }
                modalField("时间") {
                    WBDateField(text: $timeText, mode: .time, placeholder: "选择时间", height: 34)
                }
            }
            GridRow {
                modalField("类型") { typeChips }
                    .gridCellColumns(2)
            }
            GridRow {
                modalField("时长（小时）") {
                    TextField("1", text: $durationText)
                        .textFieldStyle(.plain)
                        .font(V3Font.label)
                        .foregroundStyle(V3Color.text)
                        .modifier(EventInputBox())
                }
                modalField("地点") {
                    TextField("会议室 / 线上", text: $place)
                        .textFieldStyle(.plain)
                        .font(V3Font.label)
                        .foregroundStyle(V3Color.text)
                        .modifier(EventInputBox())
                }
            }
            GridRow {
                modalField("备注") { noteEditor }
                    .gridCellColumns(2)
            }
            if !validation.isEmpty {
                GridRow {
                    Text(validation)
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.danger)
                        .gridCellColumns(2)
                }
            }
        }
        .padding(20)
    }

    private var typeChips: some View {
        HStack(spacing: 6) {
            ForEach(types, id: \.self) { t in
                let on = type == t
                Button { type = t } label: {
                    Text(t)
                        .font(.system(size: 12, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.white : V3Color.text2)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                            .fill(on ? V3Color.brand : Color.white.opacity(0.7)))
                        .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                            .strokeBorder(on ? V3Color.brand : V3Color.line, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    private var noteEditor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $note)
                .font(V3Font.label)
                .foregroundStyle(V3Color.text)
                .scrollContentBackground(.hidden)
                .frame(height: 88)
                .padding(6)
            if note.isEmpty {
                Text("补充议程、准备材料或提醒…")
                    .font(V3Font.label)
                    .foregroundStyle(V3Color.textFaint)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .allowsHitTesting(false)
            }
        }
        .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
            .strokeBorder(V3Color.line, lineWidth: 1))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let original, original.id != 0 {
                Button { onDelete(original) } label: {
                    Text("删除日程")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(V3Color.danger)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                            .strokeBorder(V3Color.danger.opacity(0.28), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            V3Button("取消", kind: .secondary) { onClose() }
                .keyboardShortcut(.cancelAction)
            V3Button(isEditing ? "保存修改" : "创建日程", kind: .primary) { submit() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private func modalField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(V3Font.captionStrong)
                .foregroundStyle(V3Color.text2)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func submit() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            validation = "请先填写日程标题"
            return
        }
        let datePart = dateText.trimmingCharacters(in: .whitespacesAndNewlines)
        let timePart = timeText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !datePart.isEmpty, !timePart.isEmpty else {
            validation = "请选择日期与时间"
            return
        }
        let hours = max(0.25, min(24, Double(durationText) ?? 1))
        let startAt = "\(datePart) \(timePart)"
        let start = DateUtil.parse(startAt) ?? Date()
        let end = start.addingTimeInterval(hours * 3600)

        var e = original ?? EventItem()
        e.title = trimmedTitle
        e.startAt = startAt
        e.endAt = DateUtil.fmt.string(from: end)
        e.type = type
        e.place = place.trimmingCharacters(in: .whitespacesAndNewlines)
        e.note = note
        onSave(e)
    }
}

// MARK: - 输入框外观（与视觉稿 .modal-b input 一致：min-height 36 / 圆角 9 / 白 85%）

private struct EventInputBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(minHeight: 36, alignment: .leading)
            .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1))
    }
}
