import SwiftUI
import AppKit

// 本地仓库详情区：工作区改动、分支（切换 / 合并 / 新建 / 删除）、提交历史。
// 所有操作都直接落在用户选定的本机目录上（LocalGitService），不经过远端接口。
//
// 维护注意：
//   · 提交走 LocalCommitSheet：先勾文件、看 diff、写提交信息（可 AI 生成），确认后才写 git。
//   · 合并冲突时不要吞掉结果：冲突文件列表与「中止合并」都放在顶部提示条里，
//     否则用户会以为合并成功了，其实工作区停在一半。
//   · 状态刷新统一走 vm.refresh；本文件不缓存任何 git 数据。

struct LocalGitPane: View {
    let repo: RepoItem
    @ObservedObject var vm: LocalGitVM
    let onEdit: (RepoItem) -> Void
    @EnvironmentObject var store: Store

    @State private var showCommit = false
    @State private var showNewBranch = false
    @State private var newBranchName = ""
    @State private var mergeTarget = ""
    @State private var showMergeConfirm = false
    @State private var deleteTarget = ""
    @State private var showDeleteConfirm = false
    @State private var detail: GitCommit?

    private var entries: [LocalGitStatusEntry] { vm.status?.entries ?? [] }
    private var branchName: String { vm.status?.branch ?? "-" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            tagLine
            if !vm.error.isEmpty {
                noticeBar(text: vm.error, tone: .danger, icon: "exclamationmark.triangle.fill")
            } else if !vm.notice.isEmpty {
                noticeBar(text: vm.notice, tone: .neutral, icon: "info.circle")
            }
            if !vm.mergeConflicts.isEmpty { conflictBar }

            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 14) {
                    workspaceCard
                    branchCard
                }
                .frame(width: 372)

                historyCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .background(DSColor.bg)
        .onAppear {
            if CommandLine.arguments.contains("--open-git-commit") { showCommit = true }
        }
        .sheet(isPresented: $showCommit) {
            LocalCommitSheet(repo: repo, vm: vm)
                .environmentObject(store)
        }
        .sheet(item: $detail) { c in
            LocalCommitDetailSheet(repo: repo, commit: c)
        }
        .alert("新建分支", isPresented: $showNewBranch) {
            TextField("如：feature/login", text: $newBranchName)
            Button("创建") {
                let name = newBranchName
                newBranchName = ""
                Task { _ = await vm.createBranch(repo, name: name) }
            }
            Button("取消", role: .cancel) { newBranchName = "" }
        } message: {
            Text("从当前分支「\(branchName)」创建并切换过去。")
        }
        .alert("合并分支", isPresented: $showMergeConfirm) {
            Button("合并") {
                let target = mergeTarget
                Task { await vm.merge(repo, branch: target) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将把「\(mergeTarget)」合并到当前分支「\(branchName)」。")
        }
        .confirmationDialog("删除分支「\(deleteTarget)」？", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) {
                let target = deleteTarget
                Task { await vm.deleteBranch(repo, name: target) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除已经合并的分支；未合并的分支 git 会拒绝删除。")
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(repo.name.isEmpty ? (repo.localPath as NSString).lastPathComponent : repo.name)
                    .font(DSFont.h2)
                    .foregroundStyle(DSColor.text)
                HStack(spacing: 5) {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundStyle(DSColor.textTertiary)
                    Text(repo.localPath)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                Button {
                    Task { await vm.refresh(repo) }
                } label: {
                    Label(vm.busy ? "处理中…" : "刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.dsPrimary)
                .disabled(vm.busy)

                Button {
                    Task { await vm.pull(repo) }
                } label: { Label("拉取", systemImage: "arrow.down.circle") }
                    .buttonStyle(.dsSecondary)
                    .disabled(vm.busy)

                Button {
                    Task { await vm.push(repo) }
                } label: { Label("推送", systemImage: "arrow.up.circle") }
                    .buttonStyle(.dsSecondary)
                    .disabled(vm.busy)

                Menu {
                    Button("获取远端（fetch）") { Task { await vm.fetch(repo) } }
                    Button("在访达中打开") {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: repo.localPath)
                    }
                    Button("编辑仓库") { onEdit(repo) }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 30)
                .disabled(vm.busy)
            }
        }
    }

    private var tagLine: some View {
        HStack(spacing: 8) {
            DSTag(text: branchName, tone: .primary)
            if let s = vm.status {
                if s.detached { DSTag(text: "游离头指针", tone: .warning) }
                if !s.upstream.isEmpty {
                    DSTag(text: "↑\(s.ahead) ↓\(s.behind)", tone: s.ahead > 0 || s.behind > 0 ? .info : .neutral)
                }
                if s.merging || s.rebasing { DSTag(text: s.rebasing ? "变基中" : "合并中", tone: .warning) }
            }
            DSTag(text: "\(entries.count) 个改动", tone: entries.isEmpty ? .success : .warning)
            Spacer(minLength: 8)
            if vm.busy, !vm.busyText.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(vm.busyText).font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
                }
            }
        }
    }

    private func noticeBar(text: String, tone: DSTag.Tone, icon: String) -> some View {
        let fg: Color = tone == .danger ? DSColor.dangerText : DSColor.textSecondary
        let bg: Color = tone == .danger ? DSColor.dangerSoft : DSColor.surfaceAlt
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(fg)
            Text(text).font(DSFont.caption).foregroundStyle(fg)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var conflictBar: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11)).foregroundStyle(DSColor.warningText)
            VStack(alignment: .leading, spacing: 3) {
                Text("有 \(vm.mergeConflicts.count) 个冲突文件，处理完并提交后才能结束合并")
                    .font(DSFont.captionStrong).foregroundStyle(DSColor.warningText)
                Text(vm.mergeConflicts.prefix(6).joined(separator: " · "))
                    .font(DSFont.micro).foregroundStyle(DSColor.warningText.opacity(0.9))
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("中止合并") { Task { await vm.abortMerge(repo) } }
                .buttonStyle(.dsSecondary)
                .disabled(vm.busy)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DSColor.warningSoft)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: 工作区

    private var workspaceCard: some View {
        DSCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "工作区改动", count: entries.count)
                if entries.isEmpty {
                    EmptyHint(text: "工作区干净，没有需要提交的改动", icon: "checkmark.circle")
                        .padding(.vertical, 10)
                } else {
                    ScrollView(showsIndicators: true) {
                        // LazyVStack：未跟踪文件可能上千条（没配 .gitignore 的仓库），一次性建视图会卡死
                        LazyVStack(spacing: 0) {
                            ForEach(entries) { e in
                                LocalChangeRow(entry: e)
                                Divider().overlay(DSColor.divider)
                            }
                        }
                    }
                    .frame(height: min(CGFloat(entries.count) * 37 + 8, 208))
                }
                HStack(spacing: 8) {
                    Button {
                        showCommit = true
                    } label: { Label("提交…", systemImage: "arrow.up.doc") }
                        .buttonStyle(.dsPrimary)
                        .disabled(vm.busy || entries.isEmpty)
                    Spacer(minLength: 0)
                    if let s = vm.status, s.stagedCount > 0 {
                        Text("\(s.stagedCount) 个已暂存")
                            .font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                    }
                }
            }
        }
    }

    // MARK: 分支

    private var branchCard: some View {
        DSCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionHeader(title: "分支", count: vm.branches.count)
                    Spacer()
                    Button("新建") { showNewBranch = true }
                        .buttonStyle(.dsSecondary)
                        .disabled(vm.busy)
                }
                ScrollView(showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(vm.branches) { b in
                            branchRow(b)
                            Divider().overlay(DSColor.divider)
                        }
                        if vm.branches.isEmpty {
                            EmptyHint(text: "还没有分支", icon: "arrow.triangle.branch")
                        }
                    }
                }
                .frame(height: min(CGFloat(max(vm.branches.count, 1)) * 36 + 6, 170))
            }
        }
    }

    private func branchRow(_ b: LocalGitBranch) -> some View {
        HStack(spacing: 8) {
            Image(systemName: b.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch")
                .font(.system(size: 11))
                .foregroundStyle(b.isCurrent ? DSColor.success : DSColor.textTertiary)
            Text(b.name)
                .font(DSFont.body)
                .foregroundStyle(DSColor.text)
                .lineLimit(1)
            if b.isCurrent { DSTag(text: "当前", tone: .success) }
            Spacer(minLength: 4)
            if !b.isCurrent {
                Menu {
                    Button("切换到此分支") { Task { await vm.checkout(repo, branch: b.name) } }
                    Button("合并到当前分支") {
                        mergeTarget = b.name
                        showMergeConfirm = true
                    }
                    Divider()
                    Button("删除分支", role: .destructive) {
                        deleteTarget = b.name
                        showDeleteConfirm = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(DSColor.textMuted)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 24)
                .disabled(vm.busy)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !b.isCurrent, !vm.busy else { return }
            Task { await vm.checkout(repo, branch: b.name) }
        }
    }

    // MARK: 提交历史

    private var historyCard: some View {
        DSCard(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    SectionHeader(title: "提交历史", count: vm.commits.count)
                    Spacer()
                    Text(branchName)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DSColor.textTertiary)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                ScrollView(showsIndicators: true) {
                    LazyVStack(spacing: 0) {
                        ForEach(vm.commits) { c in
                            CommitRow(commit: c)
                                .onTapGesture { detail = c }
                            Divider().overlay(DSColor.divider)
                        }
                        if vm.commits.isEmpty {
                            EmptyHint(text: "还没有提交记录", icon: "clock")
                                .padding(16)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 改动行

struct LocalChangeRow: View {
    let entry: LocalGitStatusEntry

    private var tone: DSTag.Tone {
        switch entry.kindLabel {
        case "新增": return .success
        case "修改": return .info
        case "删除": return .danger
        case "冲突": return .danger
        case "重命名", "复制": return .warning
        default: return .neutral
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isUntracked ? "doc.badge.plus" : "doc.text")
                .font(.system(size: 10))
                .foregroundStyle(DSColor.textTertiary)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.path)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(DSColor.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if entry.isRenamed, !entry.originalPath.isEmpty {
                    Text("原路径：\(entry.originalPath)")
                        .font(DSFont.micro)
                        .foregroundStyle(DSColor.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if entry.hasWorktreeChange || !entry.isStaged {
                DSTag(text: entry.isStaged ? "已暂存" : entry.kindLabel, tone: entry.isStaged ? .primary : tone)
            } else {
                DSTag(text: entry.kindLabel, tone: tone)
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - 本地提交详情

struct LocalCommitDetailSheet: View {
    let repo: RepoItem
    let commit: GitCommit
    @Environment(\.dismiss) private var dismiss
    @State private var diff = ""
    @State private var stats: [GitFileStat] = []
    @State private var loading = true
    @State private var error = ""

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
                        Text(diff.isEmpty ? "无 diff" : String(diff.prefix(20_000)))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(DSColor.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .padding(18)
                }
            }
            Divider()
            HStack {
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Text(repo.localPath)
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
                    .lineLimit(1)
            }
            .padding(14)
        }
        .frame(width: 760, height: 540)
        .background(DSColor.surface)
        .onAppear {
            Task {
                let root = repo.localPath
                let sha = commit.sha
                let text = await Task.detached {
                    LocalGitService.showCommit(root: root, sha: sha)
                }.value
                await MainActor.run {
                    self.diff = text
                    self.stats = GitService.parseDiff(text)
                    self.loading = false
                }
            }
        }
    }
}

// MARK: - 提交弹窗

struct LocalCommitSheet: View {
    let repo: RepoItem
    @ObservedObject var vm: LocalGitVM
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [LocalGitStatusEntry] = []
    @State private var selected: Set<String> = []
    @State private var message = ""
    @State private var diff = ""
    @State private var loading = true
    @State private var diffBusy = false
    @State private var aiBusy = false
    @State private var committing = false
    @State private var error = ""

    private var picked: [LocalGitStatusEntry] {
        entries.filter { selected.contains($0.path) }
    }

    private var branch: String { vm.status?.branch ?? "-" }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                fileColumn
                    .frame(width: 330)
                Divider()
                editorColumn
            }
            Divider()
            footer
        }
        .frame(width: 960, height: 660)
        .background(DSColor.surface)
        .onAppear { Task { await load() } }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("提交改动").font(DSFont.h3).foregroundStyle(DSColor.text)
                Text("\(repo.name) · \(branch) · 已选 \(picked.count)/\(entries.count) 个文件")
                    .font(DSFont.caption).foregroundStyle(DSColor.textMuted)
            }
            Spacer()
            if loading { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private var fileColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("变更文件").font(DSFont.captionStrong).foregroundStyle(DSColor.textSecondary)
                Spacer()
                Button(selected.count == entries.count ? "全不选" : "全选") {
                    selected = selected.count == entries.count ? [] : Set(entries.map { $0.path })
                    Task { await refreshDiff() }
                }
                .buttonStyle(.plain)
                .font(DSFont.micro)
                .foregroundStyle(DSColor.primary)
                .disabled(entries.isEmpty)
            }
            .padding(.horizontal, 14).padding(.top, 12)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { e in
                        fileRow(e)
                    }
                    if entries.isEmpty, !loading {
                        EmptyHint(text: "没有可提交的改动", icon: "checkmark.circle")
                            .padding(14)
                    }
                }
            }
            Text("提交只包含勾选的文件；未勾选的改动会留在工作区。")
                .font(.system(size: 10.5))
                .foregroundStyle(DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.bottom, 12)
        }
    }

    private func fileRow(_ e: LocalGitStatusEntry) -> some View {
        let on = selected.contains(e.path)
        return HStack(spacing: 8) {
            Image(systemName: on ? "checkmark.square.fill" : "square")
                .font(.system(size: 13))
                .foregroundStyle(on ? DSColor.primary : DSColor.textTertiary)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.path)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(DSColor.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(e.kindLabel + (e.isStaged ? " · 已暂存" : ""))
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture {
            if on { selected.remove(e.path) } else { selected.insert(e.path) }
            Task { await refreshDiff() }
        }
    }

    private var editorColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("改动预览").font(DSFont.captionStrong).foregroundStyle(DSColor.textSecondary)
                Spacer()
                if diffBusy { ProgressView().controlSize(.small) }
                if diff.count > 60_000 {
                    Text("仅显示前 6 万字符").font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 6)

            ScrollView([.vertical, .horizontal]) {
                Text(diff.isEmpty ? (diffBusy ? "正在读取 diff…" : "没有可预览的文本改动（可能是二进制文件）") : String(diff.prefix(60_000)))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(diff.isEmpty ? DSColor.textTertiary : DSColor.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
            }
            .frame(height: 300)
            .background(DSColor.surfaceAlt.opacity(0.5))

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("提交信息").font(DSFont.captionStrong).foregroundStyle(DSColor.textSecondary)
                    Spacer()
                    Button {
                        Task { await generateMessage() }
                    } label: {
                        Label(aiBusy ? "生成中…" : "AI 生成", systemImage: "sparkles")
                    }
                    .buttonStyle(.dsSecondary)
                    .disabled(aiBusy || committing || picked.isEmpty)
                }
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $message)
                        .font(.system(size: 12.5))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(DSColor.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(DSColor.borderStrong, lineWidth: 1)
                        )
                    if message.isEmpty {
                        Text("写一句改了什么，或点「AI 生成」根据 diff 自动生成")
                            .font(.system(size: 12.5))
                            .foregroundStyle(DSColor.textTertiary)
                            .padding(.horizontal, 12).padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 118)
            }
            .padding(14)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if !error.isEmpty {
                Text(error)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.dangerText)
                    .lineLimit(2)
                    .help(error)
            }
            Spacer()
            Button("取消") { dismiss() }
                .buttonStyle(.dsSecondary)
                .keyboardShortcut(.cancelAction)
                .disabled(committing)
            Button {
                Task { await commit() }
            } label: {
                Label(committing ? "提交中…" : "提交 \(picked.count) 个文件", systemImage: "arrow.up.doc.fill")
            }
            .buttonStyle(.dsPrimary)
            .disabled(committing || aiBusy || loading || picked.isEmpty)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    // MARK: 动作

    private func load() async {
        do {
            let root = repo.localPath
            let st = try await Task.detached { try LocalGitService.status(root: root) }.value
            entries = st.entries
            selected = Set(st.entries.map { $0.path })
            loading = false
            await refreshDiff()
        } catch let err {
            error = err.localizedDescription
            loading = false
        }
    }

    private func refreshDiff() async {
        let list = picked
        guard !list.isEmpty else {
            diff = ""
            return
        }
        diffBusy = true
        let root = repo.localPath
        let paths = Array(Set(list.flatMap { $0.pathspec })).sorted()
        let text = await Task.detached { LocalGitService.workingDiff(root: root, paths: paths) }.value
        diff = text
        diffBusy = false
    }

    private func generateMessage() async {
        guard !picked.isEmpty else { return }
        aiBusy = true
        error = ""
        do {
            message = try await CommitMessageAI.generate(branch: branch, entries: picked,
                                                         diff: diff, store: store)
        } catch let err {
            error = "AI 生成失败：\(err.localizedDescription)"
        }
        aiBusy = false
    }

    private func commit() async {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            error = "先写提交信息，或点「AI 生成」"
            return
        }
        let list = picked
        guard !list.isEmpty else { return }
        committing = true
        error = ""
        let root = repo.localPath
        do {
            _ = try await Task.detached {
                try LocalGitService.commit(root: root, message: text, entries: list)
            }.value
            await vm.refresh(repo)
            dismiss()
        } catch let err {
            error = err.localizedDescription
            committing = false
        }
    }
}
