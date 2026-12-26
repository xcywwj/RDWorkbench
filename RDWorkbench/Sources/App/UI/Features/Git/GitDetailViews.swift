import SwiftUI

// Git 详情区：提交列表、提交行、提交详情弹窗（diff 统计 + AI 评审）。
// 数据来源：GitVM 已加载的提交 / PR、GitService.diff（点开某条提交时才拉）、AgentRunner（slug: code-review）。
// 维护注意：提交与进行中任务的自动挂接（#编号优先、其次关键词）靠 GitInsight.matchCommits，纯本地匹配；
//          diff 只截前 6000 字展示、前 9000 字送 AI，否则大提交会让弹窗卡死、token 也顶不住。

struct GitDetailPane: View {
    let selectedRepo: RepoItem?
    @ObservedObject var vm: GitVM
    @ObservedObject var localVM: LocalGitVM
    let onEdit: (RepoItem) -> Void
    @EnvironmentObject var store: Store
    @State private var detail: GitCommit?

    /// 当前分支提交 ↔ 进行中任务的自动挂接（#编号 优先，其次关键词）
    private var linkedTasks: [String: TaskItem] {
        let open = store.tasks.filter { TaskStatus.open.contains($0.status) }
        var map: [String: TaskItem] = [:]
        for m in GitInsight.matchCommits(vm.commits, to: open) {
            for c in m.commits { map[c.sha] = m.task }
        }
        return map
    }

    var body: some View {
        // 本地仓库走 /usr/bin/git（工作区 / 提交 / 分支 / 合并），远端仓库保持原 Gitea 只读视图
        if let repo = selectedRepo, repo.isLocal {
            LocalGitPane(repo: repo, vm: localVM, onEdit: onEdit)
                .environmentObject(store)
        } else {
            remoteBody
        }
    }

    private var remoteBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let repo = selectedRepo {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(repo.name)
                                .font(DSFont.h2)
                                .foregroundStyle(DSColor.text)
                            Text(vm.meta?.fullName ?? "\(repo.owner)/\(repo.repoName)")
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.textMuted)
                        }
                        Spacer()
                        HStack(spacing: 8) {
                            Button {
                                Task { await vm.sync(repo, store: store) }
                            } label: {
                                Label(vm.busy ? "更新中…" : "更新", systemImage: vm.busy ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                            }
                            .buttonStyle(.dsPrimary).disabled(vm.busy)
                            Button("编辑") { onEdit(repo) }
                                .buttonStyle(.dsSecondary)
                        }
                    }

                    HStack(spacing: 8) {
                        DSTag(text: vm.meta?.language ?? "-", tone: .primary)
                        DSTag(text: "开放 PR \(vm.meta?.openPRs ?? 0)", tone: .info)
                        DSTag(text: "开放 Issue \(vm.meta?.openIssues ?? 0)", tone: .warning)
                        DSTag(text: "分支 \(vm.branches.count)", tone: .neutral)
                        Spacer(minLength: 8)
                        Text(vm.message)
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textTertiary)
                            .lineLimit(1)
                    }

                    HStack {
                        Text("分支").font(DSFont.body).foregroundStyle(DSColor.textSecondary)
                        Picker("", selection: Binding(get: { vm.selectedBranch }, set: { nb in
                            Task { await vm.selectBranch(repo, branch: nb, store: store) }
                        })) {
                            ForEach(vm.branches) { Text($0.name).tag($0.name) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu).frame(width: 220).disabled(vm.busy)
                        Spacer(minLength: 0)
                    }
                }

                DSCard(padding: 0) {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 0) {
                            let taskMap = linkedTasks
                            ForEach(vm.commits) { c in
                                CommitRow(commit: c, linkedTask: taskMap[c.sha])
                                    .onTapGesture { detail = c }
                                Divider().overlay(DSColor.divider)
                            }
                            if vm.commits.isEmpty {
                                EmptyHint(text: "当前分支没有缓存的提交记录，点击右上角「更新」拉取", icon: "clock.arrow.circlepath")
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 8)
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)

                if !vm.pulls.isEmpty {
                    DSCard(padding: DSSpacing.cardPaddingCompact) {
                        SectionHeader(title: "待处理合并请求", count: vm.pulls.count)
                        ForEach(vm.pulls.prefix(6)) { p in
                            HStack(spacing: 8) {
                                Text("#\(p.number)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(DSColor.primary)
                                Text(p.title)
                                    .font(DSFont.body)
                                    .foregroundStyle(DSColor.text)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Text(p.author)
                                    .font(DSFont.caption)
                                    .foregroundStyle(DSColor.textTertiary)
                            }
                            .padding(.vertical, 5)
                        }
                    }
                }
            } else {
                VStack {
                    DSEmptyState(systemName: "arrow.triangle.branch",
                                 title: "选择一个仓库",
                                 message: "左侧点开任意仓库查看提交记录，或先添加一个仓库。")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DSColor.bg)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 28)
        .background(DSColor.bg)
        .sheet(item: $detail) { c in
            if let repo = selectedRepo {
                CommitDetailSheet(repo: repo, commit: c)
            }
        }
    }
}

struct CommitRow: View {
    let commit: GitCommit
    /// 自动挂接到的进行中任务（#编号 / 关键词匹配），有则显示状态标签
    var linkedTask: TaskItem? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(commit.headline)
                        .font(DSFont.bodyStrong)
                        .foregroundStyle(DSColor.text)
                        .lineLimit(1)
                    if let t = linkedTask {
                        DSTag(text: "「\(t.title)」· \(t.status)", tone: .success)
                    }
                }
                HStack(spacing: 6) {
                    Text(commit.author).font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                    Text(DateUtil.relative(commit.date)).font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
                }
            }
            Spacer(minLength: 8)
            Text(commit.shortSha)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DSColor.primary)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(DSColor.primarySoft)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

struct CommitDetailSheet: View {
    let repo: RepoItem
    let commit: GitCommit
    @Environment(\.dismiss) private var dismiss
    @State private var diff = ""
    @State private var stats: [GitFileStat] = []
    @State private var loading = true
    @State private var error = ""
    @State private var aiResult = ""
    @State private var aiBusy = false
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(commit.headline).font(DSFont.h3).foregroundStyle(DSColor.text)
                HStack(spacing: 8) {
                    Text(commit.shortSha).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(DSColor.primary)
                    Text(commit.author).font(.system(size: 11.5)).foregroundStyle(DSColor.textMuted)
                    Text(DateUtil.relative(commit.date)).font(.system(size: 11.5)).foregroundStyle(DSColor.textTertiary)
                    Spacer()
                    Text("\(stats.count) 个文件 · +\(stats.reduce(0) { $0 + $1.added }) / -\(stats.reduce(0) { $0 + $1.removed })")
                        .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(DSColor.textMuted)
                }
            }
            .padding(18)
            Divider()
            if loading {
                VStack { ProgressView().padding(40); Spacer() }
            } else if !error.isEmpty {
                Text(error).font(.system(size: 12.5)).foregroundStyle(DSColor.dangerText).padding(18)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(stats, id: \.self) { s in
                            HStack(spacing: 8) {
                                Image(systemName: "doc").font(.system(size: 10)).foregroundStyle(DSColor.textTertiary)
                                Text(s.file).font(.system(size: 12.5)).foregroundStyle(DSColor.text)
                                Spacer()
                                Text("+\(s.added)").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(DSColor.successText)
                                Text("-\(s.removed)").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(DSColor.dangerText)
                            }
                        }
                        Divider().padding(.vertical, 6)
                        Text(diff.isEmpty ? "无 diff" : String(diff.prefix(6000)))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(DSColor.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .padding(18)
                }
            }
            Divider()
            if !aiResult.isEmpty {
                ScrollView {
                    MarkdownView(text: aiResult)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(DSSpacing.cardPaddingCompact)
                }
                .frame(height: 200)
                .background(DSColor.primarySoft.opacity(0.35))
                Divider()
            }
            HStack {
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(aiBusy ? "评审中…" : "AI 评审") { Task { await review() } }.disabled(aiBusy || diff.isEmpty)
                if let url = URL(string: commit.htmlUrl) {
                    Link("在 Gitea 打开", destination: url)
                }
            }
            .padding(14)
        }
        .frame(width: 760, height: 540)
        .background(DSColor.surface)
        .onAppear {
            Task {
                do {
                    let d = try await GitService.diff(repo, sha: commit.sha)
                    await MainActor.run {
                        self.diff = d
                        self.stats = GitService.parseDiff(d)
                        self.loading = false
                    }
                } catch {
                    await MainActor.run {
                        self.error = error.localizedDescription
                        self.loading = false
                    }
                }
            }
        }
    }

    /// 调用「代码评审」Agent，输入为本次提交的文件清单、增删统计与 diff 片段
    private func review() async {
        aiBusy = true
        let fileSummary = stats.map { "- \($0.file)  +\($0.added)/-\($0.removed)" }.joined(separator: "\n")
        let trimmedDiff = String(diff.prefix(9000))
        let context = """
        仓库：\(repo.owner)/\(repo.repoName)
        提交：\(commit.shortSha)  作者：\(commit.author)  时间：\(commit.date)
        提交说明：\(commit.message)

        变更文件（共 \(stats.count) 个）：
        \(fileSummary)

        diff：
        \(trimmedDiff)
        """
        do {
            _ = try await AgentRunner.streamInto(slug: "code-review", context: context,
                                                 input: "这是本次提交的完整改动", store: store,
                                                 onText: { partial in aiResult = partial })
            aiBusy = false
        } catch {
            aiResult = "评审失败：\(error.localizedDescription)"; aiBusy = false
        }
    }
}
