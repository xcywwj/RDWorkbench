import SwiftUI
import AppKit

// 项目详情：一个项目的任务、成员、Git 仓库与文档，关联项都可在这里调整。
// 文档走后端知识库（kb_document.project_id），上传后属于本项目；移除归属后不再出现在本项目。
struct ProjectDetailView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var remote: RemoteSession
    @Environment(\.dismiss) private var dismiss

    let project: Project

    @State private var docs: [RemoteKbDocument] = []
    @State private var loadingDocs = false
    @State private var uploading = false
    @State private var message = ""
    @State private var editing: Project?
    /// 任务/文档超过 10 条时先折叠，点「查看全部」再展开
    @State private var showAllTasks = false
    @State private var showAllDocs = false

    /// 详情页拿到的是值快照；仓库/负责人改动后必须从 store 重新取，否则界面停在旧值
    private var current: Project {
        store.projects.first(where: { $0.id == project.id }) ?? project
    }
    private var tasks: [TaskItem] { store.tasks.filter { $0.projectId == current.id } }
    private var visibleTasks: [TaskItem] { showAllTasks ? tasks : Array(tasks.prefix(10)) }
    private var visibleDocs: [RemoteKbDocument] { showAllDocs ? docs : Array(docs.prefix(10)) }
    private var linkedRepos: [RepoItem] {
        let ids = Set(current.repoIdList)
        return store.repos.filter { ids.contains($0.id) }
    }
    private var memberNames: [String] {
        store.members.map(\.name).filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(DSColor.divider)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    infoCard
                    tasksCard
                    membersCard
                    docsCard
                    reposCard
                }
                .padding(22)
            }
        }
        .frame(minWidth: 900, minHeight: 720)
        .background(DSColor.bg)
        .task { await loadDocs() }
        .sheet(item: $editing) { p in
            ProjectForm(item: Binding(get: { p }, set: { editing = $0 })) { saved in
                let err = await store.saveProjectAndWait(saved)
                if err == nil { editing = nil }
                return err
            } onCancel: { editing = nil }
            .environmentObject(store)
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(current.name).font(DSFont.h2).foregroundStyle(DSColor.text)
                    DSTag(text: current.status, tone: current.status == "进行中" ? .primary : .neutral)
                }
                MarkdownInlineText(text: current.summary.isEmpty ? "还没有一句话说明" : MDParser.compact(current.summary))
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
                    .lineLimit(1)
            }
            Spacer()
            if !message.isEmpty {
                Text(message).font(DSFont.caption).foregroundStyle(DSColor.textMuted).lineLimit(1)
            }
            Button("编辑项目") { editing = project }.buttonStyle(.dsSecondary)
            Button("关闭") { dismiss() }.buttonStyle(.dsSecondary)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    // MARK: - 基本信息

    private var infoCard: some View {
        DSCard {
            VStack(alignment: .leading, spacing: 10) {
                DSSectionHeader(title: "基本信息")
                VStack(spacing: 0) {
                    InfoRow(label: "负责人", value: current.owner.isEmpty ? "未指派" : current.owner)
                    Divider().overlay(DSColor.divider)
                    InfoRow(label: "周期", value: "\(current.startDate.isEmpty ? "未设置" : current.startDate) → \(current.dueDate.isEmpty ? "未设置" : current.dueDate)")
                    Divider().overlay(DSColor.divider)
                    InfoRow(label: "进度", value: "\(current.progress)%")
                    Divider().overlay(DSColor.divider)
                    if current.risk.isEmpty {
                        InfoRow(label: "风险", value: "无")
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            Text("风险")
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.textMuted)
                                .frame(width: 168, alignment: .leading)
                            MarkdownView(text: current.risk, size: 12.5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 7)
                    }
                }
            }
        }
    }

    // MARK: - 关联任务

    private var tasksCard: some View {
        DSCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    DSSectionHeader(title: "关联任务", caption: "\(tasks.count) 个")
                    Spacer()
                    Text("在看板里调整项目归属").font(DSFont.caption).foregroundStyle(DSColor.textFaint)
                }
                if tasks.isEmpty {
                    EmptyHint(text: "这个项目还没有任务", icon: "checklist")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(visibleTasks.enumerated()), id: \.element.id) { idx, t in
                            HStack(spacing: 10) {
                                DSTag(text: t.status, tone: t.status == "已完成" ? .success : .primary)
                                Text(t.title).font(DSFont.body).foregroundStyle(DSColor.text).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(t.assignee.isEmpty ? "未指派" : t.assignee)
                                    .font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
                                Text(t.dueDate).font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(DSColor.textFaint)
                            }
                            .padding(.vertical, 8)
                            if idx < visibleTasks.count - 1 { Divider().overlay(DSColor.divider) }
                        }
                        if tasks.count > 10 {
                            Button(showAllTasks ? "收起" : "查看全部 \(tasks.count) 个任务") {
                                showAllTasks.toggle()
                            }
                            .buttonStyle(.plain)
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.primary)
                            .padding(.top, 8)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 成员

    private var membersCard: some View {
        DSCard {
            VStack(alignment: .leading, spacing: 10) {
                DSSectionHeader(title: "负责成员", caption: "选择负责人")
                HStack(spacing: 8) {
                    Picker("", selection: Binding(
                        get: { current.owner },
                        set: { newValue in
                            var p = project
                            p.owner = newValue
                            store.saveProject(p)
                            message = "负责人已改为 \(newValue)"
                        })) {
                        Text("未指派").tag("")
                        ForEach(memberNames, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 220)
                    Text("成员可在「员工沟通」里维护；这里只选谁负责这个项目")
                        .font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - 文档

    private var docsCard: some View {
        DSCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    DSSectionHeader(title: "项目文档", caption: "\(docs.count) 份 · 存服务端知识库")
                    Spacer()
                    if loadingDocs { ProgressView().controlSize(.small) }
                    Button {
                        uploadDocs()
                    } label: {
                        Label(uploading ? "上传中…" : "上传文档", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.dsPrimary)
                    .disabled(uploading)
                }
                if docs.isEmpty {
                    EmptyHint(text: "还没有文档。上传后自动归属本项目，AI 问答选「本项目」时会用它。", icon: "doc.text")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(visibleDocs.enumerated()), id: \.element.id) { idx, d in
                            HStack(spacing: 10) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 12)).foregroundStyle(DSColor.textMuted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.fileName ?? d.title ?? "文档")
                                        .font(DSFont.body).foregroundStyle(DSColor.text).lineLimit(1)
                                    Text("\(d.fileSize ?? 0) 字节 · \(d.updatedAt ?? "")")
                                        .font(DSFont.caption).foregroundStyle(DSColor.textFaint)
                                }
                                Spacer(minLength: 0)
                                Button("移除归属") {
                                    Task { await setProject(d.id, nil) }
                                }
                                .buttonStyle(.plain)
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.dangerText)
                            }
                            .padding(.vertical, 8)
                            if idx < visibleDocs.count - 1 { Divider().overlay(DSColor.divider) }
                        }
                        if docs.count > 10 {
                            Button(showAllDocs ? "收起" : "查看全部 \(docs.count) 份文档") {
                                showAllDocs.toggle()
                            }
                            .buttonStyle(.plain)
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.primary)
                            .padding(.top, 8)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Git 仓库

    private var reposCard: some View {
        DSCard {
            VStack(alignment: .leading, spacing: 10) {
                DSSectionHeader(title: "关联 Git 仓库", caption: "\(linkedRepos.count) 个 · 仓库配置在本机")
                if store.repos.isEmpty {
                    EmptyHint(text: "还没有仓库，先到「Git 审阅」添加", icon: "arrow.triangle.branch")
                } else {
                    VStack(spacing: 0) {
                        ForEach(store.repos) { r in
                            let linked = current.repoIdList.contains(r.id)
                            HStack(spacing: 10) {
                                Text(r.name).font(DSFont.body).foregroundStyle(DSColor.text).lineLimit(1)
                                Spacer(minLength: 0)
                                Toggle("", isOn: Binding(
                                    get: { linked },
                                    set: { on in toggleRepo(r.id, on: on) }))
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.mini)
                            }
                            .padding(.vertical, 7)
                            Divider().overlay(DSColor.divider)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 动作

    private func toggleRepo(_ repoId: Int64, on: Bool) {
        var ids = current.repoIdList
        if on { if !ids.contains(repoId) { ids.append(repoId) } } else { ids.removeAll { $0 == repoId } }
        var p = project
        p.repoIds = ids.map(String.init).joined(separator: ",")
        store.saveProject(p)
        message = on ? "已关联仓库" : "已取消关联"
    }

    private func loadDocs() async {
        loadingDocs = true
        docs = (try? await remote.kbDocuments(projectId: current.id)) ?? []
        loadingDocs = false
    }

    private func uploadDocs() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        uploading = true
        Task {
            for url in urls {
                do {
                    try await remote.uploadKbDocument(projectId: current.id, fileURL: url)
                } catch {
                    message = "上传失败：\(error.localizedDescription)"
                }
            }
            await loadDocs()
            uploading = false
            message = "已上传 \(urls.count) 个文档"
        }
    }

    private func setProject(_ id: Int64, _ projectId: Int64?) async {
        do {
            try await remote.setKbDocumentProject(id: id, projectId: projectId)
            await loadDocs()
            message = "已移除归属"
        } catch {
            message = "操作失败：\(error.localizedDescription)"
        }
    }
}
