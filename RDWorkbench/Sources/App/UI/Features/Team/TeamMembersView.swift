import SwiftUI

// 团队 / 成员：成员档案、状态与工作负载的表格，连同「AI 生成考核草稿」入口。
// 数据来源：Store.members / tasks / reports；考核草稿走 AgentRunner（slug: member-review）。
// 维护注意：成员表同时被「设置 → 团队成员管理」嵌用，嵌在设置页时不要再加页面级 padding/背景，
//          否则卡片会缩进两次。表单行统一用 FormRow / FormRowVertical（见 UI/Components/FormControls.swift）。

// MARK: - 团队成员

/// 团队成员管理（嵌入「设置」页使用）
struct MembersView: View {
    @EnvironmentObject var store: Store
    @State private var showForm = false
    @State private var editing = Member()
    @State private var reviewTarget: Member?
    @State private var reviewResult = ""
    @State private var reviewBusy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                DSSectionHeader(title: "团队成员管理",
                                caption: "档案、状态与工作负载 · 共 \(store.members.count) 人")
                Spacer()
                Button { editing = Member(); showForm = true } label: { Label("添加成员", systemImage: "plus") }
                    .buttonStyle(.dsPrimary)
            }

            Card(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text("成员").frame(width: 148, alignment: .leading)
                        Text("角色").frame(width: 128, alignment: .leading)
                        Text("状态").frame(width: 74, alignment: .leading)
                        Text("负载").frame(width: 150, alignment: .leading)
                        Text("备注").frame(maxWidth: .infinity, alignment: .leading)
                        Text("").frame(width: 48)
                    }
                    .font(DSFont.captionStrong)
                    .foregroundStyle(DSColor.textTertiary)
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(DSColor.surfaceAlt)

                    ForEach(store.members) { m in
                        Divider().overlay(DSColor.divider)
                        HStack(spacing: 12) {
                            HStack(spacing: 9) {
                                DSAvatar(name: m.name, size: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(m.name).font(DSFont.bodyStrong).foregroundStyle(DSColor.text)
                                    Text(m.email.isEmpty ? "未填邮箱" : m.email)
                                        .font(DSFont.caption)
                                        .foregroundStyle(DSColor.textTertiary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 148, alignment: .leading)
                            Text(m.role.isEmpty ? "—" : m.role)
                                .font(DSFont.body)
                                .foregroundStyle(DSColor.textSecondary)
                                .lineLimit(1)
                                .frame(width: 128, alignment: .leading)
                            DSTag.status(m.status)
                                .frame(width: 74, alignment: .leading)
                            HStack(spacing: 7) {
                                DSProgressBar(value: Double(m.load) / 100,
                                              tint: m.load >= 90 ? DSColor.danger : DSColor.primary,
                                              height: 5)
                                    .frame(width: 72)
                                Text("\(m.load)%")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(m.load >= 90 ? DSColor.dangerText : DSColor.textMuted)
                            }
                            .frame(width: 150, alignment: .leading)
                            Text(m.note.isEmpty ? "—" : m.note)
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.textTertiary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            HStack(spacing: 4) {
                                Button {
                                    Task { await generateReview(for: m) }
                                } label: {
                                    Image(systemName: "sparkles").font(.system(size: 12))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(DSColor.primary)
                                .help("AI 生成考核草稿")
                                Button {
                                    editing = m; showForm = true
                                } label: {
                                    Image(systemName: "pencil").font(.system(size: 12))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(DSColor.textTertiary)
                                .help("编辑成员")
                            }
                            .frame(width: 48)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 10)
                    }
                    if store.members.isEmpty {
                        DSEmptyState(systemName: "person.2",
                                     title: "还没有成员",
                                     message: "先录入团队成员，任务才能指派到人、负载才能统计。",
                                     actionTitle: "添加成员") { editing = Member(); showForm = true }
                    }
                }
            }
        }
        .sheet(isPresented: $showForm) {
            MemberForm(item: $editing) { saved in store.saveMember(saved) } onCancel: { showForm = false }
        }
        .sheet(isPresented: Binding(get: { reviewTarget != nil }, set: { if !$0 { reviewTarget = nil } })) {
            MemberReviewSheet(member: reviewTarget, busy: reviewBusy, result: reviewResult) { text in
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }

    /// 调用「成员考核」Agent：上下文为该成员的任务、负载、汇报记录
    private func generateReview(for m: Member) async {
        reviewBusy = true
        reviewResult = ""
        await MainActor.run { reviewTarget = m }
        let myTasks = store.tasks.filter { $0.assignee == m.name }
        let myReports = store.reports.filter { $0.memberId == m.id }
        var parts: [String] = ["## 成员基本信息\n" + AIContext.members([m])]
        if !myTasks.isEmpty { parts.append("## 负责任务\n" + AIContext.tasks(myTasks)) }
        if !myReports.isEmpty { parts.append("## 个人汇报\n" + AIContext.reports(myReports, store: store)) }
        do {
            _ = try await AgentRunner.streamInto(slug: "member-review", context: parts.joined(separator: "\n\n"),
                                                 input: "周期：本季度", store: store,
                                                 onText: { partial in reviewResult = partial })
            reviewBusy = false
        } catch {
            reviewResult = "生成失败：\(error.localizedDescription)"; reviewBusy = false
        }
    }
}

struct MemberReviewSheet: View {
    let member: Member?
    let busy: Bool
    let result: String
    let onCopy: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("成员考核草稿 · \(member?.name ?? "")").font(DSFont.h3)
                Text("由 AI 依据本机数据生成，结论需管理者人工确认后再使用").font(.system(size: 11.5)).foregroundStyle(DSColor.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(18)
            Divider()
            if busy {
                VStack { ProgressView().padding(30); Text("考核 Agent 推理中…").font(.system(size: 12)).foregroundStyle(DSColor.textMuted); Spacer() }
            } else {
                ScrollView {
                MarkdownView(text: result)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DSSpacing.cardPaddingCompact)
            }
            }
            Divider()
            HStack {
                Button("复制") { onCopy(result) }.disabled(result.isEmpty)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
        }
        .frame(width: 680, height: 560)
        .background(DSColor.surface)
    }
}

struct MemberForm: View {
    @Binding var item: Member
    let onSave: (Member) -> Void
    let onCancel: () -> Void
    @EnvironmentObject var store: Store

    @State private var name = ""
    @State private var role = ""
    @State private var email = ""
    @State private var status = "在岗"
    @State private var load: Double = 50
    @State private var note = ""
    private let statuses = ["在岗", "出差", "请假", "离职"]

    var body: some View {
        VStack(spacing: 0) {
            Text(item.id == 0 ? "添加成员" : "编辑成员").font(DSFont.h3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                FormRow("姓名") { TextField("", text: $name).wbTextField() }
                FormRow("角色") { TextField("如：后端负责人", text: $role).wbTextField() }
                FormRow("邮箱") { TextField("", text: $email).wbTextField() }
                FormRow("状态") {
                    Picker("", selection: $status) {
                        ForEach(statuses, id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.segmented)
                }
                FormRow("负载 \(Int(load))%") { Slider(value: $load, in: 0...100, step: 5).tint(DSColor.primary) }
                FormRowVertical("备注") {
                    TextEditor(text: $note).font(.system(size: 13)).frame(height: 60)
                        .dsTextArea()
                }
            }
            .padding(20)
            Divider()
            HStack {
                Button("取消") { onCancel() }.buttonStyle(.dsSecondary).keyboardShortcut(.cancelAction)
                Spacer()
                if item.id != 0 {
                    Button("删除", role: .destructive) { store.deleteMember(item.id); onCancel() }
                }
                Button(item.id == 0 ? "添加" : "保存") {
                    var m = item
                    m.name = name.isEmpty ? "未命名" : name
                    m.role = role; m.email = email; m.status = status; m.load = Int(load); m.note = note
                    onSave(m); onCancel()
                }
                .buttonStyle(.dsPrimary)
            }
            .padding(20)
        }
        .frame(width: 480)
        .background(DSColor.surface)
        .onAppear {
            name = item.name; role = item.role; email = item.email; status = item.status
            load = Double(item.load); note = item.note
        }
    }
}
