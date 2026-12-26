import SwiftUI

// 任务表单弹窗：标题、所属项目、执行人、状态与优先级芯片、截止日期、任务描述。
// 数据来源：Store.projects / members，保存成功后关闭表单。
// 维护注意：状态与优先级芯片的配色统一取 DSColor.tone，别在这里另起一套颜色；
//          新建时标题为空会落成「未命名任务」，与看板上卡片行的兜底文案保持一致。
//          已有任务打开时先显示只读预览（任务描述按 Markdown 渲染，表格/列表/代码块走 MarkdownView），
//          点「编辑」才切到表单；新建任务直接进编辑态。预览读的是 item 原值，草稿改动在「取消」时丢弃。

struct TaskForm: View {
    @Binding var item: TaskItem
    let onSave: (TaskItem) async -> String?
    let onCancel: () -> Void
    @EnvironmentObject var store: Store
    @EnvironmentObject var app: AppState

    @State private var title = ""
    @State private var detail = ""
    @State private var assignee = ""
    @State private var status = "待办"
    @State private var priority = "中"
    @State private var dueDate = ""
    @State private var projectId: Int64 = 0
    @State private var editing = false
    @State private var saving = false
    @State private var saveError: String?

    private let statuses = TaskStatus.all
    private let priorities = ["高", "中", "低"]

    private var isNew: Bool { item.id == 0 }

    private var projectName: String {
        store.projects.first { $0.id == item.projectId }?.name ?? "无"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            Group {
                if editing { editor } else { preview }
            }
            .frame(height: 497)
            .disabled(saving)

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                footer.disabled(saving)
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
        }
        .frame(width: 520)
        .background(DSColor.surface)
        .interactiveDismissDisabled(saving)
        .onAppear {
            loadDraft()
            editing = isNew
        }
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(editing ? (isNew ? "新建任务" : "编辑任务") : "任务详情")
                .font(DSFont.h3).foregroundStyle(DSColor.text)
            Text(editing ? "保存后进入任务看板，可拖拽调整状态与顺序" : "预览 · 任务描述已按 Markdown 排版，点「编辑」可修改")
                .font(.system(size: 11.5)).foregroundStyle(DSColor.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 16)
    }

    // MARK: - 只读预览

    private var preview: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Text(item.title.isEmpty ? "未命名任务" : item.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(DSColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 24) {
                        previewField("所属项目", value: projectName)
                        previewField("执行人", value: item.assignee.isEmpty ? "未指派" : item.assignee)
                    }
                    HStack(spacing: 8) {
                        DSTag.status(item.status)
                        DSTag.priority(item.priority)
                        if !item.dueDate.isEmpty {
                            Label(item.dueDate, systemImage: "calendar")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(DSColor.textTertiary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).fill(DSColor.surfaceAlt))
                .overlay(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).stroke(DSColor.border, lineWidth: 1))

                VStack(alignment: .leading, spacing: 6) {
                    formLabel("任务描述")
                    if item.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("暂无描述")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textTertiary)
                            .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).fill(DSColor.surface))
                            .overlay(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).stroke(DSColor.border, lineWidth: 1))
                    } else {
                        MarkdownView(text: item.detail)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).fill(DSColor.surface))
                            .overlay(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).stroke(DSColor.border, lineWidth: 1))
                    }
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
        }
    }

    private func previewField(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DSColor.textTertiary)
            Text(value)
                .font(DSFont.body)
                .foregroundStyle(DSColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 编辑表单

    private var editor: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    formLabel("标题")
                    TextField("一句话说清这个任务", text: $title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(DSColor.text)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).fill(DSColor.surfaceAlt))
                        .overlay(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).stroke(DSColor.border, lineWidth: 1))
                }

                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        formLabel("所属项目")
                        Picker("", selection: $projectId) {
                            Text("无").tag(Int64(0))
                            ForEach(store.projects) { Text($0.name).tag($0.id) }
                        }
                        .pickerStyle(.menu).labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        formLabel("执行人")
                        Picker("", selection: $assignee) {
                            Text("未指派").tag("")
                            ForEach(store.members) { Text($0.name).tag($0.name) }
                        }
                        .pickerStyle(.menu).labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    formLabel("状态")
                    HStack(spacing: 6) {
                        ForEach(statuses, id: \.self) { s in
                            chip(s, selected: status == s, tone: DSColor.tone(forStatus: s)) { status = s }
                        }
                        Spacer(minLength: 0)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    formLabel("优先级")
                    HStack(spacing: 6) {
                        ForEach(priorities, id: \.self) { p in
                            chip(p, selected: priority == p, tone: DSColor.tone(forPriority: p)) { priority = p }
                        }
                        Spacer(minLength: 0)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    formLabel("截止日期")
                    WBDateField(text: $dueDate, mode: .date, placeholder: "选择日期（可留空）", height: 34)
                }

                VStack(alignment: .leading, spacing: 6) {
                    formLabel("任务描述")
                    TextEditor(text: $detail)
                        .scrollContentBackground(.hidden)
                        .font(DSFont.body).foregroundStyle(DSColor.text)
                        .frame(height: 110)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).fill(DSColor.surface))
                        .overlay(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).stroke(DSColor.border, lineWidth: 1))
                    Text("支持 Markdown，保存后在预览中渲染")
                        .font(.system(size: 11)).foregroundStyle(DSColor.textTertiary)
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
        }
    }

    // MARK: - 底部操作栏

    private var footer: some View {
        HStack {
            if editing {
                Button("取消") {
                    if isNew {
                        onCancel()
                    } else {
                        // 取消编辑 = 丢弃草稿并回到只读预览，不关闭弹窗
                        loadDraft()
                        saveError = nil
                        editing = false
                    }
                }
                .buttonStyle(.dsSecondary)
                .keyboardShortcut(.cancelAction)
            } else {
                Button("关闭") { onCancel() }
                    .buttonStyle(.dsSecondary)
                    .keyboardShortcut(.cancelAction)
            }
            Spacer()
            if item.id != 0 {
                Button { handOffToAgent() } label: {
                    Label("交给管家", systemImage: "sparkles")
                }
                .buttonStyle(.dsSecondary)
                Button("删除", role: .destructive) { store.deleteTask(item.id); onCancel() }
            }
            if editing {
                Button(saving ? "保存中…" : (isNew ? "创建任务" : "保存")) { save() }
                    .buttonStyle(.dsPrimary)
            } else {
                Button("编辑") {
                    loadDraft()
                    editing = true
                }
                .buttonStyle(.dsPrimary)
            }
        }
    }

    // MARK: - 草稿与保存

    /// 带任务上下文跳到 AI 助手（后端按 contextType/contextId 注入任务详情与动态）。
    private func handOffToAgent() {
        let title = item.title.isEmpty ? "未命名任务" : item.title
        app.chatContext = ChatContext(
            type: "task",
            id: item.id,
            label: "任务 · \(title)",
            prefill: "请帮我看看这个任务，给个推进建议：\(title)")
        onCancel()
        app.requestedModule = .hermes
    }

    private func loadDraft() {
        title = item.title; detail = item.detail; assignee = item.assignee
        status = item.status; priority = item.priority; dueDate = item.dueDate; projectId = item.projectId
    }

    private func save() {
        guard !saving else { return }
        var t = item
        t.title = title.isEmpty ? "未命名任务" : title
        t.detail = detail; t.assignee = assignee; t.status = status
        t.priority = priority; t.dueDate = dueDate; t.projectId = projectId
        saving = true
        saveError = nil
        Task { @MainActor in
            saveError = await onSave(t)
            saving = false
            if saveError == nil { onCancel() }
        }
    }

    private func formLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(DSColor.textMuted)
    }

    private func chip(_ label: String, selected: Bool, tone: (text: Color, soft: Color), action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? tone.text : DSColor.textMuted)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.control - 2, style: .continuous)
                        .fill(selected ? tone.soft : DSColor.surfaceAlt)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DSRadius.control - 2, style: .continuous)
                        .stroke(selected ? tone.text.opacity(0.5) : DSColor.borderSoft, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}
