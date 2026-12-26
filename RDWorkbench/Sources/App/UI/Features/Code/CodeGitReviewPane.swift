import SwiftUI
import AppKit

// 代码模块 · Git 审阅详情区（v3「Atmosphere」）。
// 选中仓库后的工作区改动 / 分支 / 提交历史都在这里：数据与动作仍走 LocalGitVM +
// LocalGitService（与 Git/ 目录下旧的 LocalGitPane 一致，那个文件仍被 Git 详情页复用，未改）。
//
// 维护注意：
//   · 提交走 LocalCommitSheet：先勾文件、看 diff、写提交信息（可 AI 生成），确认后才写 git。
//   · 合并冲突时不要吞掉结果：冲突文件列表与「中止合并」都放在顶部提示条里。
//   · 状态刷新统一走 vm.refresh；本文件不缓存任何 git 数据。

struct CodeGitReviewPane: View {
    let repo: RepoItem
    @ObservedObject var vm: LocalGitVM
    @EnvironmentObject var store: Store

    @State private var showCommit = false
    @State private var showNewBranch = false
    @State private var newBranchName = ""
    @State private var mergeTarget = ""
    @State private var showMergeConfirm = false
    @State private var deleteTarget = ""
    @State private var showDeleteConfirm = false
    @State private var detail: GitCommit?
    @State private var showAllCommits = false

    private enum NoticeTone { case danger, neutral }

    private var entries: [LocalGitStatusEntry] { vm.status?.entries ?? [] }
    private var branchName: String { vm.status?.branch ?? "-" }
    private var visibleCommits: [GitCommit] {
        showAllCommits ? vm.commits : Array(vm.commits.prefix(12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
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

    // MARK: 状态标签行

    private var tagLine: some View {
        HStack(spacing: 8) {
            V3Tag(branchName, tone: .brand)
            if let s = vm.status {
                if s.detached { V3Tag("游离头指针", tone: .todo) }
                if !s.upstream.isEmpty {
                    V3Tag("↑\(s.ahead) ↓\(s.behind)", tone: s.ahead > 0 || s.behind > 0 ? .doing : .neutral)
                }
                if s.merging || s.rebasing { V3Tag(s.rebasing ? "变基中" : "合并中", tone: .todo) }
            }
            V3Tag("\(entries.count) 个改动", tone: entries.isEmpty ? .done : .todo)
            Spacer(minLength: 8)
            if vm.busy, !vm.busyText.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(vm.busyText).font(V3Font.caption).foregroundStyle(V3Color.text3)
                }
            }
        }
    }

    private func noticeBar(text: String, tone: NoticeTone, icon: String) -> some View {
        let fg: Color = tone == .danger ? V3Color.danger : V3Color.text2
        let bg: Color = tone == .danger ? V3Color.dangerBg : V3Color.neutralBg
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(fg)
            Text(text).font(V3Font.caption).foregroundStyle(fg)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var conflictBar: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11)).foregroundStyle(V3Color.warning)
            VStack(alignment: .leading, spacing: 3) {
                Text("有 \(vm.mergeConflicts.count) 个冲突文件，处理完并提交后才能结束合并")
                    .font(V3Font.captionStrong).foregroundStyle(V3Color.warning)
                Text(vm.mergeConflicts.prefix(6).joined(separator: " · "))
                    .font(V3Font.microRegular).foregroundStyle(V3Color.warning.opacity(0.9))
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            V3Button("中止合并", kind: .secondary) { Task { await vm.abortMerge(repo) } }
                .disabled(vm.busy)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(V3Color.warningBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func cardTitle(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title).font(V3Font.labelStrong).foregroundStyle(V3Color.text)
            Text("\(count)").font(V3Font.num(11)).foregroundStyle(V3Color.text3)
            Spacer(minLength: 0)
        }
    }

    // MARK: 工作区改动

    private var workspaceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardTitle("工作区改动", count: entries.count)
            if entries.isEmpty {
                V3EmptyHint(text: "工作区干净，没有需要提交的改动")
            } else {
                ScrollView(showsIndicators: true) {
                    // LazyVStack：未跟踪文件可能上千条（没配 .gitignore 的仓库），一次性建视图会卡死
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { e in
                            CodeGitChangeRow(entry: e)
                            Rectangle().fill(V3Color.line).frame(height: 1)
                        }
                    }
                }
                .frame(height: min(CGFloat(entries.count) * 37 + 8, 208))
            }
            HStack(spacing: 8) {
                V3Button("提交…", systemName: "arrow.up.doc", kind: .primary) {
                    showCommit = true
                }
                .disabled(vm.busy || entries.isEmpty)
                Spacer(minLength: 0)
                if let s = vm.status, s.stagedCount > 0 {
                    Text("\(s.stagedCount) 个已暂存")
                        .font(V3Font.microRegular).foregroundStyle(V3Color.text3)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3SolidCard()
    }

    // MARK: 分支

    private var branchCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("分支").font(V3Font.labelStrong).foregroundStyle(V3Color.text)
                Text("\(vm.branches.count)").font(V3Font.num(11)).foregroundStyle(V3Color.text3)
                Spacer(minLength: 4)
                V3Button("新建", kind: .mini) { showNewBranch = true }
                    .disabled(vm.busy)
            }
            if vm.branches.isEmpty {
                V3EmptyHint(text: "还没有分支")
            } else {
                ScrollView(showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(vm.branches) { b in
                            branchRow(b)
                            Rectangle().fill(V3Color.line).frame(height: 1)
                        }
                    }
                }
                .frame(height: min(CGFloat(max(vm.branches.count, 1)) * 36 + 6, 170))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3SolidCard()
    }

    private func branchRow(_ b: LocalGitBranch) -> some View {
        HStack(spacing: 8) {
            Image(systemName: b.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch")
                .font(.system(size: 11))
                .foregroundStyle(b.isCurrent ? V3Color.success : V3Color.text3)
            Text(b.name)
                .font(V3Font.label)
                .foregroundStyle(V3Color.text)
                .lineLimit(1)
            if b.isCurrent { V3Tag("当前", tone: .done) }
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
                        .foregroundStyle(V3Color.text3)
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
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("提交历史").font(V3Font.labelStrong).foregroundStyle(V3Color.text)
                Text("\(vm.commits.count)").font(V3Font.num(11)).foregroundStyle(V3Color.text3)
                Spacer(minLength: 8)
                Text(branchName)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(V3Color.text3)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Rectangle().fill(V3Color.line).frame(height: 1)

            if vm.commits.isEmpty {
                V3EmptyHint(text: "还没有提交记录").padding(16)
            } else {
                VStack(spacing: 0) {
                    ForEach(visibleCommits) { c in
                        CodeGitCommitRow(commit: c)
                            .contentShape(Rectangle())
                            .onTapGesture { detail = c }
                        Rectangle().fill(V3Color.line).frame(height: 1).padding(.horizontal, 16)
                    }
                }
                if vm.commits.count > 12 {
                    HStack {
                        Spacer()
                        if showAllCommits {
                            V3LinkButton("收起") { showAllCommits = false }
                        } else {
                            V3LinkButton("查看全部 \(vm.commits.count) 条 →") { showAllCommits = true }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .v3SolidCard()
    }
}

// MARK: - 改动行（v3）

private struct CodeGitChangeRow: View {
    let entry: LocalGitStatusEntry

    private var tone: V3Tag.Tone {
        switch entry.kindLabel {
        case "新增": return .done
        case "修改": return .doing
        case "删除", "冲突": return .high
        case "重命名", "复制": return .todo
        default: return .neutral
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isUntracked ? "doc.badge.plus" : "doc.text")
                .font(.system(size: 10))
                .foregroundStyle(V3Color.text3)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.path)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if entry.isRenamed, !entry.originalPath.isEmpty {
                    Text("原路径：\(entry.originalPath)")
                        .font(V3Font.microRegular)
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if entry.hasWorktreeChange || !entry.isStaged {
                V3Tag(entry.isStaged ? "已暂存" : entry.kindLabel, tone: entry.isStaged ? .brand : tone)
            } else {
                V3Tag(entry.kindLabel, tone: tone)
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - 提交行（v3）

private struct CodeGitCommitRow: View {
    let commit: GitCommit

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(commit.headline)
                    .font(V3Font.bodyStrong)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(commit.author).font(V3Font.caption).foregroundStyle(V3Color.text2)
                    Text(DateUtil.relative(commit.date)).font(V3Font.caption).foregroundStyle(V3Color.text3)
                }
            }
            Spacer(minLength: 8)
            Text(String(commit.sha.prefix(8)))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(V3Color.brand)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(V3Color.brandSoft, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
    }
}
