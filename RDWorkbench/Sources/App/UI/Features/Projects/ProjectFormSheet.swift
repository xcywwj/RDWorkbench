import SwiftUI

// 项目表单弹窗：新建 / 编辑项目，含工期快捷选项（开始日期 + N 天 = 截止日期）与关联仓库多选。
// 数据来源：Store.members / repos，保存走 store.saveProject；仓库关联只存 repoId 列表。
// 维护注意：工期芯片的选中态是「反算」出来的（比较开始/截止日期），不是独立状态，
//          所以改了日期它们会自动失焦；标题为空时按「未命名项目」落库，别当校验失败处理。

struct ProjectForm: View {
    @Binding var item: Project
    let onSave: (Project) async -> String?
    let onCancel: () -> Void
    @EnvironmentObject var store: Store

    @State private var name = ""
    @State private var summary = ""
    @State private var owner = ""
    @State private var status = "进行中"
    @State private var startDate = ""
    @State private var dueDate = ""
    @State private var risk = ""
    @State private var repoIds: [Int64] = []
    @State private var saving = false
    @State private var saveError: String?

    private let statuses = ["规划中", "进行中", "待评审", "已暂停", "已完成"]
    /// 工期快捷选项（天）：点击后 截止 = 开始 + N 天
    private let quickDurations = [1, 2, 3, 5, 10]

    var body: some View {
        VStack(spacing: 0) {
            Text(item.id == 0 ? "新建项目" : "编辑项目")
                .font(DSFont.h3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FormRow("项目名称") { TextField("", text: $name).wbTextField() }
                    FormRow("负责人") {
                        Picker("", selection: $owner) {
                            Text("未指派").tag("")
                            ForEach(store.members) { Text($0.name).tag($0.name) }
                        }.pickerStyle(.menu).labelsHidden()
                    }
                    FormRow("状态") {
                        Picker("", selection: $status) {
                            ForEach(statuses, id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.segmented)
                    }
                    FormRowVertical("关联仓库") { repoLinkField }
                    FormRow("工期") {
                        HStack(spacing: 6) {
                            ForEach(quickDurations, id: \.self) { d in
                                durationChip(d)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    FormRow("开始日期") { WBDateField(text: $startDate, mode: .date, placeholder: "选择开始日期") }
                    FormRow("截止日期") { WBDateField(text: $dueDate, mode: .date, placeholder: "选择截止日期") }
                    FormRowVertical("项目简介") {
                        TextEditor(text: $summary).font(.system(size: 13)).frame(height: 70)
                            .dsTextArea()
                    }
                    FormRowVertical("风险与阻塞") {
                        TextEditor(text: $risk).font(.system(size: 13)).frame(height: 50)
                            .dsTextArea()
                    }
                }
                .padding(20)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DSColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                Button("取消") { onCancel() }.buttonStyle(.dsSecondary).keyboardShortcut(.cancelAction)
                Spacer()
                if item.id != 0 {
                    Button("删除", role: .destructive) {
                        if item.id != 0 { store.deleteProject(item.id) }
                        onCancel()
                    }
                }
                Button(saving ? "保存中…" : (item.id == 0 ? "创建" : "保存")) {
                    guard !saving else { return }
                    var p = item
                    p.name = name.isEmpty ? "未命名项目" : name
                    p.summary = summary; p.owner = owner; p.status = status
                    p.startDate = startDate; p.dueDate = dueDate; p.risk = risk
                    p.repoIds = repoIds.map(String.init).joined(separator: ",")
                    saving = true
                    saveError = nil
                    Task { @MainActor in
                        let err = await onSave(p)
                        saving = false
                        if let err {
                            saveError = err
                        } else {
                            onCancel()
                        }
                    }
                }
                .buttonStyle(.dsPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(saving)
                }
            }
            .padding(20)
        }
        .frame(width: 520, height: 560)
        .background(DSColor.surface)
        .onAppear {
            name = item.name; summary = item.summary; owner = item.owner; status = item.status
            startDate = item.startDate; dueDate = item.dueDate; risk = item.risk
            repoIds = item.repoIdList
        }
    }

    /// 关联仓库字段：无仓库时给引导，有仓库时给多选芯片
    @ViewBuilder
    private var repoLinkField: some View {
        if store.repos.isEmpty {
            Text("还没有仓库，到「Git 审阅」页添加后可关联，日报与总结会自动带出仓库提交")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textTertiary)
        } else {
            VStack(alignment: .leading, spacing: 7) {
                Text("选中后，生成日报 / 工作总结时会自动汇集这些仓库的提交")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DSColor.textTertiary)
                repoChips
            }
        }
    }

    /// 关联仓库多选芯片
    private var repoChips: some View {
        FlowChipList(all: store.repos.map { ChipItem(id: $0.id, name: $0.name) },
                     selected: repoIds) { id in
            if let idx = repoIds.firstIndex(of: id) { repoIds.remove(at: idx) } else { repoIds.append(id) }
        }
    }

    /// 工期快捷芯片：开始为空时先取今天，截止 = 开始 + N 天
    private func applyDuration(_ days: Int) {
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd"
        let base = f.date(from: startDate) ?? Date()
        if startDate.isEmpty { startDate = f.string(from: base) }
        if let due = cal.date(byAdding: .day, value: days, to: base) {
            dueDate = f.string(from: due)
        }
    }

    /// 当前 截止-开始 是否正好等于 N 天（用于芯片选中态）
    private func isDurationActive(_ days: Int) -> Bool {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd"
        guard let s = f.date(from: startDate), let e = f.date(from: dueDate) else { return false }
        return Calendar.current.dateComponents([.day], from: s, to: e).day == days
    }

    private func durationChip(_ days: Int) -> some View {
        let active = isDurationActive(days)
        return Button {
            applyDuration(days)
        } label: {
            Text("\(days)天")
                .font(DSFont.captionStrong)
                .foregroundStyle(active ? DSColor.primary : DSColor.textSecondary)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.tag + 2, style: .continuous)
                        .fill(active ? DSColor.primarySoft : DSColor.surfaceAlt)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DSRadius.tag + 2, style: .continuous)
                        .stroke(active ? DSColor.primaryBorder : DSColor.borderSoft, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("开始日期 + \(days) 天 = 截止日期")
    }
}
