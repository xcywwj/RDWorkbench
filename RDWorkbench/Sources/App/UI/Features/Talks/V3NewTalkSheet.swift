import SwiftUI

// 「+ 新建谈话」的居中模态表单（设计稿「新增/编辑触发」：620 宽 / 18 圆角 / 玻璃阴影 / 两列字段）。
// 由 TalksView 以遮罩浮层方式呈现；提交后追加一条待沟通记录并选中进入详情继续编辑。
// 维护注意：日期时间仍存本地字符串 `yyyy-MM-dd HH:mm`（DateUtil.fmt）。

struct NewTalkInput {
    var memberId: Int64
    var talkDate: String
    var category: String
    var mood: String
    var goal: String
    var genPlan: Bool
}

struct V3NewTalkModal: View {
    let defaultMemberId: Int64
    let defaultDate: String
    let onSave: (NewTalkInput) -> Void
    let onClose: () -> Void

    @State private var memberId: Int64
    @State private var dateText: String
    @State private var category: String
    @State private var mood: String
    @State private var goal: String
    @State private var genPlan: Bool = false
    @State private var validation = ""

    private let categories = ["工作状态", "心理状态", "绩效反馈", "职业发展", "冲突协调", "其他"]
    private let moods = ["积极", "平稳", "焦虑", "低落"]

    init(defaultMemberId: Int64, defaultDate: String,
         onSave: @escaping (NewTalkInput) -> Void,
         onClose: @escaping () -> Void) {
        self.defaultMemberId = defaultMemberId
        self.defaultDate = defaultDate
        self.onSave = onSave
        self.onClose = onClose
        _memberId = State(initialValue: defaultMemberId)
        _dateText = State(initialValue: defaultDate)
        _category = State(initialValue: "工作状态")
        _mood = State(initialValue: "平稳")
        _goal = State(initialValue: "")
    }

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
                Text("新建谈话")
                    .font(V3Font.h3)
                    .foregroundStyle(V3Color.text)
                Text("填写基本信息，创建后可在详情里继续补充摘要与 AI 方案")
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

    @EnvironmentObject var store: Store

    private var formBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow {
                    modalField("谈话成员") { memberMenu }
                    modalField("谈话时间") {
                        WBDateField(text: $dateText, mode: .dateTime,
                                    placeholder: "选择日期与时间", height: 34)
                    }
                }
                GridRow {
                    modalField("谈话类型") { chipRow(category, items: categories) { category = $0 } }
                        .gridCellColumns(2)
                }
                GridRow {
                    modalField("情绪状态") { chipRow(mood, items: moods) { mood = $0 } }
                        .gridCellColumns(2)
                }
                GridRow {
                    modalField("沟通目的 · 这次为什么谈") { goalEditor }
                        .gridCellColumns(2)
                }
                GridRow {
                    Toggle(isOn: $genPlan) {
                        Text("创建后立即生成 AI 沟通方案")
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.text2)
                    }
                    .toggleStyle(.checkbox)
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
        }
        .padding(20)
    }

    private var memberMenu: some View {
        Menu {
            Button("未关联") { memberId = 0 }
            if !store.members.isEmpty { Divider() }
            ForEach(store.members) { m in
                Button(m.name) { memberId = m.id }
            }
        } label: {
            HStack(spacing: 6) {
                Text(memberName)
                    .font(V3Font.label)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(V3Color.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .modifier(NewTalkInputBox())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var memberName: String {
        if memberId == 0 { return "未关联" }
        return store.members.first { $0.id == memberId }?.name ?? "未关联"
    }

    private var goalEditor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $goal)
                .font(V3Font.label)
                .foregroundStyle(V3Color.text)
                .scrollContentBackground(.hidden)
                .frame(height: 88)
                .padding(6)
            if goal.isEmpty {
                Text("例：上周迭代连续延期两次，想跟他确认排期是怎么拍的、卡在哪")
                    .font(V3Font.label)
                    .foregroundStyle(V3Color.textFaint)
                    .lineLimit(2)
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
            Spacer(minLength: 0)
            V3Button("取消", kind: .secondary) { onClose() }
                .keyboardShortcut(.cancelAction)
            V3Button("创建谈话", kind: .primary) { submit() }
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

    private func chipRow(_ current: String, items: [String], onPick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.self) { c in
                let on = current == c
                Button { onPick(c) } label: {
                    Text(c)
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

    private func submit() {
        let trimmedGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        if genPlan && trimmedGoal.isEmpty {
            validation = "生成 AI 方案前请先填写沟通目的"
            return
        }
        onSave(NewTalkInput(memberId: memberId,
                            talkDate: dateText.trimmingCharacters(in: .whitespacesAndNewlines),
                            category: category,
                            mood: mood,
                            goal: trimmedGoal,
                            genPlan: genPlan))
    }
}

// MARK: - 输入框外观（.modal-b input：min-height 36 / 圆角 9 / 白 85%）

private struct NewTalkInputBox: ViewModifier {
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
