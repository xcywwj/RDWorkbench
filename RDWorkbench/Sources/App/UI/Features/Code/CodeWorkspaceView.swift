import SwiftUI
import AppKit

// 代码模块（macOS 原生，v3「Atmosphere」）：合并原来的「Git 审阅」+ 服务端代码仓库配置 + 本机同步/编译 + 内嵌 OpenIDEA。
//
// 数据：仓库清单来自服务端 /api/v1/code/repos（V26 code_repo），不再读本地 SQLite 的 repos 表。
// 第一次打开会把本地旧仓库（有 local_path 的）迁移成服务端配置（只迁一次，记 meta）。
// 执行：点「同步 / 编译 / 打开 OpenIDEA」→ 服务端下发 device job → 本机 DeviceExecutor 执行 →
//      轮询 /api/v1/devices/jobs/{id} → 刷新仓库快照。devices 存了 deviceId，必须持久（见 DeviceExecutor）。
//
// 视觉（子页面视觉稿 P07）：status-rail（lead「Git 审阅」+ 仓库 N / 本地提交 N）→
//      玻璃面板「仓库列表」：两列 repo 卡（仓库名 + 状态 tag、分支/提交数 meta、commit 行
//      code + message + 日期）；面板头右侧的分段控件切换「Git 审阅 / 构建 · OpenIDEA」。
//      选中的仓库在下方的审阅面板里展开：Git 审阅 = CodeGitReviewPane（改动/分支/提交历史），
//      构建 · OpenIDEA = 同步快照 / 编译命令 / 输出。点「打开 OpenIDEA」整页切到 WKWebView 内嵌 IDE。

struct CodeWorkspaceView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var remote: RemoteSession

    @StateObject private var localVM = LocalGitVM()
    @State private var repos: [RemoteCodeRepo] = []
    @State private var devices: [RemoteDeviceInfo] = []
    @State private var selectedId: Int64 = 0
    @State private var tab: DetailTab = .review
    @State private var loading = false
    @State private var errorText = ""
    @State private var busy: [Int64: String] = [:]
    @State private var notice: [Int64: String] = [:]
    @State private var showForm = false
    @State private var editing: RemoteCodeRepo?
    @State private var ide: IDESession?
    @State private var ideReload = 0
    @State private var confirmDelete: RemoteCodeRepo?
    /// 每个仓库最近的本机提交（repo 卡上的 commit 行 + 「本地提交」胶囊计数）
    @State private var repoCommits: [Int64: [GitCommit]] = [:]
    @State private var toast: String?

    enum DetailTab: String, CaseIterable {
        case review = "Git 审阅"
        case build = "构建 · OpenIDEA"
    }

    enum JobKind { case sync, build, ide }

    private struct IDESession: Identifiable {
        let id = UUID()
        let url: URL
        let repoId: Int64
        let repoName: String
    }

    private var selectedRepo: RemoteCodeRepo? {
        repos.first { $0.id == selectedId }
    }

    private var totalLocalCommits: Int {
        repoCommits.values.reduce(0) { $0 + $1.count }
    }

    var body: some View {
        Group {
            if let s = ide {
                ideScreen(s)
            } else {
                mainPage
            }
        }
        .task { await initialLoad() }
        .onChange(of: selectedId) { _, newId in
            Task { await onSelectionChanged(newId) }
        }
        .onChange(of: localVM.commits) { _, _ in
            Task { await refreshCommitPreviews() }
        }
        .sheet(isPresented: $showForm) {
            CodeRepoForm(repo: editing, devices: devices,
                         localDeviceId: remote.device.deviceId,
                         onClose: { showForm = false },
                         onSaved: { saved in
                             selectedId = saved.id
                             Task { await reload(keepSelection: saved.id) }
                         })
                .environmentObject(remote)
                .environmentObject(store)
        }
        .alert(item: $confirmDelete) { repo in
            Alert(title: Text("删除「\(repo.name)」？"),
                  message: Text("只删除服务端配置，不会删除本地目录。"),
                  primaryButton: .destructive(Text("删除")) {
                      Task { await deleteRepo(repo) }
                  },
                  secondaryButton: .cancel())
        }
    }

    // MARK: - 主页面

    private var mainPage: some View {
        V3Page(scroll: true) {
            statusRail
            if !errorText.isEmpty { errorBanner }
            repoListPanel
            if let repo = selectedRepo {
                detailPanel(repo)
            } else if !repos.isEmpty {
                V3EmptyHint(text: "选一个仓库", detail: "点上面的仓库卡开始审阅")
            }
        }
        .v3Toast($toast)
    }

    // MARK: - 状态胶囊条

    private var statusRail: some View {
        V3StatusRail {
            V3LeadPill("Git 审阅")
            V3Pill("仓库", count: "\(repos.count)")
            V3Pill("本地提交", count: "\(totalLocalCommits)")
            Spacer()
            if loading { ProgressView().controlSize(.small) }
            V3IconButton("arrow.clockwise") {
                Task {
                    await reload()
                    if let r = selectedRepo { await refreshLocal(r) }
                }
            }
            .help("刷新仓库与本地状态")
            V3Button("拉取远端", systemName: "arrow.down.circle", kind: .secondary) {
                pullSelected()
            }
            .disabled(localVM.busy)
            V3Button("新建审阅", systemName: "plus", kind: .primary) {
                editing = nil
                showForm = true
            }
        }
    }

    private var errorBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(V3Color.danger)
            Text(errorText)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.danger)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(V3Color.dangerBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - 仓库列表（玻璃面板 + 两列 repo 卡）

    private var repoListPanel: some View {
        V3Panel {
            VStack(spacing: 0) {
                V3PanelHeader("仓库列表") {
                    V3SegmentedControl(options: DetailTab.allCases, selection: $tab) { $0.rawValue }
                }
                if repos.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 14),
                        GridItem(.flexible(), spacing: 14)
                    ], spacing: 14) {
                        ForEach(repos) { r in
                            repoCard(r)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            V3EmptyHint(
                text: "还没有代码仓库",
                detail: "填服务端配置（名称 / 设备 / 本地目录 / 编译命令），Git 与编译都在本机执行"
            )
            V3Button("新建审阅", systemName: "plus", kind: .primary) {
                editing = nil
                showForm = true
            }
        }
        .padding(16)
    }

    private func repoCard(_ r: RemoteCodeRepo) -> some View {
        let selected = r.id == selectedId
        let tag = repoTagVisual(r)
        return Button {
            select(r)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 9) {
                    Text(r.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(V3Color.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    V3Tag(tag.text, tone: tag.tone)
                }
                .padding(.bottom, 10)

                Text(metaLine(r))
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let commits = repoCommits[r.id], !commits.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(commits.prefix(2))) { c in
                            repoCommitRow(c)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v3SolidCard()
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                        .strokeBorder(V3Color.brand.opacity(0.5), lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func repoCommitRow(_ c: GitCommit) -> some View {
        HStack(spacing: 8) {
            Text(String(c.sha.prefix(7)))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(V3Color.brand)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(V3Color.brandSoft, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(c.headline)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text2)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(shortDate(c.date))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(V3Color.text3)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .top) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
    }

    private func metaLine(_ r: RemoteCodeRepo) -> String {
        let live = r.id == selectedId ? localVM.status : nil
        let branch = live?.branch ?? (r.branch?.isEmpty == false ? r.branch! : (r.defaultBranch ?? "—"))
        var parts: [String] = ["分支 \(branch)", "本地提交 \(repoCommits[r.id]?.count ?? 0) 条"]
        let dirty = live?.changedCount ?? r.dirtyCount ?? 0
        if dirty > 0 { parts.append("改动 \(dirty)") }
        let ahead = live?.ahead ?? r.ahead ?? 0
        if ahead > 0 { parts.append("待推送 \(ahead)") }
        let behind = live?.behind ?? r.behind ?? 0
        if behind > 0 { parts.append("待拉取 \(behind)") }
        if r.isMissing { parts.append("本地目录缺失") }
        return parts.joined(separator: " · ")
    }

    private func repoTagVisual(_ r: RemoteCodeRepo) -> (text: String, tone: V3Tag.Tone) {
        if r.isMissing { return ("目录缺失", .high) }
        switch r.status {
        case "error": return ("出错", .high)
        case "unknown", "": return ("未同步", .neutral)
        default: break
        }
        let live = r.id == selectedId ? localVM.status : nil
        let dirty = live?.changedCount ?? r.dirtyCount ?? 0
        let ahead = live?.ahead ?? r.ahead ?? 0
        if dirty > 0 { return ("有改动", .doing) }
        if ahead > 0 { return ("待推送", .doing) }
        return ("已同步", .done)
    }

    private func shortDate(_ s: String) -> String {
        guard s.count >= 10 else { return s }
        let start = s.index(s.startIndex, offsetBy: 5)
        let end = s.index(s.startIndex, offsetBy: 10)
        return String(s[start..<end])
    }

    // MARK: - 选中仓库的审阅面板

    private func detailPanel(_ repo: RemoteCodeRepo) -> some View {
        V3Panel {
            VStack(spacing: 0) {
                detailHeader(repo)
                if repo.isMissing { missingBanner(repo) }
                if let note = notice[repo.id], !note.isEmpty { noticeBar(note) }
                if let b = busy[repo.id] { busyBar(b) }
                if tab == .review {
                    CodeGitReviewPane(repo: repoItem(repo), vm: localVM)
                        .environmentObject(store)
                        .id("review-\(repo.id)")
                } else {
                    buildPane(repo)
                }
            }
        }
    }

    private func detailHeader(_ repo: RemoteCodeRepo) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(repo.name)
                        .font(V3Font.h2)
                        .foregroundStyle(V3Color.text)
                        .lineLimit(1)
                    V3Tag(repo.statusText, tone: statusToneV3(repo))
                    if let b = repo.branch, !b.isEmpty {
                        V3Tag(b, tone: .brand)
                    }
                    if !repo.deviceId.isEmpty {
                        V3Tag("设备 \(String(repo.deviceId.prefix(8)))", tone: .neutral)
                            .help(repo.deviceId)
                    }
                }
                HStack(spacing: 5) {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundStyle(V3Color.text3)
                    Text(repo.localPath)
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            V3Button("同步", systemName: "arrow.triangle.2.circlepath", kind: .secondary) {
                Task { await runJob(repo, .sync) }
            }
            .disabled(busy[repo.id] != nil || repo.isMissing)

            V3Button("编译", systemName: "hammer", kind: .secondary) {
                Task { await runJob(repo, .build) }
            }
            .disabled(busy[repo.id] != nil || repo.buildCommand.isEmpty || repo.isMissing)

            V3Button("打开 OpenIDEA", systemName: "chevron.left.forwardslash.chevron.right", kind: .primary) {
                Task { await runJob(repo, .ide) }
            }
            .disabled(busy[repo.id] != nil || repo.isMissing)

            Menu {
                Button("推送") { Task { await localVM.push(repoItem(repo)) } }
                Button("获取远端（fetch）") { Task { await localVM.fetch(repoItem(repo)) } }
                Button("在访达中显示") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: repo.localPath)
                }
                Button("编辑仓库") {
                    editing = repo
                    showForm = true
                }
                Divider()
                Button("删除", role: .destructive) { confirmDelete = repo }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(V3Color.text3)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(V3Color.line, lineWidth: 1)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 30)
            .disabled(busy[repo.id] != nil)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
        .overlay(alignment: .bottom) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
    }

    private func statusToneV3(_ r: RemoteCodeRepo) -> V3Tag.Tone {
        switch r.status {
        case "ok": return .done
        case "missing": return .todo
        case "error": return .high
        default: return .neutral
        }
    }

    private func missingBanner(_ repo: RemoteCodeRepo) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(V3Color.warning)
            VStack(alignment: .leading, spacing: 3) {
                Text("本地目录不存在：\(repo.localPath)")
                    .font(V3Font.captionStrong)
                    .foregroundStyle(V3Color.warning)
                Text("换目录了？选择新目录后会加进目录历史，并自动再同步一次。")
                    .font(V3Font.microRegular)
                    .foregroundStyle(V3Color.warning.opacity(0.9))
            }
            Spacer(minLength: 8)
            V3Button("选择新目录…", kind: .secondary) {
                pickNewDirectory(repo)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(V3Color.warningBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 18)
        .padding(.top, 12)
    }

    private func noticeBar(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(V3Color.text3)
            Text(text)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(V3Color.neutralBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    private func busyBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    // MARK: - 构建 · OpenIDEA 详情

    private func buildPane(_ repo: RemoteCodeRepo) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    buildCard("最近同步") {
                        kv("分支", (repo.branch?.isEmpty == false) ? repo.branch! : "—")
                        kv("最新提交", repo.shortSha.isEmpty ? "—" : "\(repo.shortSha) \(repo.headSubject ?? "")")
                        kv("工作区改动", "\(repo.dirtyCount ?? 0) 个" + (((repo.ahead ?? 0) + (repo.behind ?? 0) > 0) ? " · ↑\(repo.ahead ?? 0) ↓\(repo.behind ?? 0)" : ""))
                        kv("同步时间", shortTime(repo.lastSyncAt))
                        if let m = repo.lastSyncMessage, !m.isEmpty {
                            kv("结果", m)
                        }
                    }
                    buildCard("编译") {
                        HStack(alignment: .top, spacing: 10) {
                            Text("命令")
                                .font(V3Font.caption)
                                .foregroundStyle(V3Color.text3)
                                .frame(width: 70, alignment: .leading)
                            Text(repo.buildCommand.isEmpty ? "未配置，点右上角 ⋯ → 编辑仓库填写" : repo.buildCommand)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(V3Color.text2)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        kv("最近构建", buildSummary(repo))
                        if let m = repo.lastBuildMessage, !m.isEmpty {
                            kv("结果", m)
                        }
                    }
                }
                if let out = repo.lastBuildOutput, !out.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("构建输出（末尾）")
                            .font(V3Font.labelStrong)
                            .foregroundStyle(V3Color.text)
                        ScrollView(.vertical, showsIndicators: true) {
                            Text(out)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(V3Color.text2)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 280)
                        .padding(10)
                        .background(V3Color.surfaceAlt, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .v3SolidCard()
                }
            }
            .padding(16)
        }
    }

    private func buildCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(V3Font.labelStrong)
                .foregroundStyle(V3Color.text)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .v3SolidCard()
    }

    private func kv(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(key)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private func buildSummary(_ repo: RemoteCodeRepo) -> String {
        guard let ok = repo.lastBuildOk else { return "—" }
        let t = shortTime(repo.lastBuildAt)
        return ok ? "成功 · \(t)" : "失败 · \(t)"
    }

    private func shortTime(_ s: String?) -> String {
        guard let s, s.count >= 16 else { return "—" }
        let end = s.index(s.startIndex, offsetBy: 16)
        return String(s[..<end]).replacingOccurrences(of: "T", with: " ")
    }

    // MARK: - 内嵌 OpenIDEA

    private func ideScreen(_ s: IDESession) -> some View {
        V3Page {
            V3StatusRail {
                V3LeadPill("Git 审阅")
                V3Pill("OpenIDEA")
                V3Pill("仓库", count: s.repoName)
                Spacer()
                V3Button("重载", systemName: "arrow.clockwise", kind: .secondary) { ideReload += 1 }
                V3Button("在浏览器打开", systemName: "safari", kind: .secondary) { NSWorkspace.shared.open(s.url) }
                V3Button("关闭 IDE", systemName: "xmark", kind: .secondary) { ide = nil }
            }
            V3Panel(fill: true) {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 12))
                            .foregroundStyle(V3Color.brand)
                        Text("OpenIDEA · \(s.repoName)")
                            .font(V3Font.labelStrong)
                            .foregroundStyle(V3Color.text)
                        Text("127.0.0.1:\(String(s.url.port ?? 0))")
                            .font(V3Font.num(11, .medium))
                            .foregroundStyle(V3Color.text3)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(V3Color.line).frame(height: 1)
                    }
                    OpenIDEAEmbeddedView(url: s.url)
                        .id("\(s.id.uuidString)-\(ideReload)")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    // MARK: - 数据与动作

    @MainActor
    private func initialLoad() async {
        await reload()
        await migrateOldLocalReposIfNeeded()
    }

    @MainActor
    private func reload(keepSelection: Int64? = nil) async {
        loading = keepSelection == nil
        defer { loading = false }
        do {
            let list = try await remote.codeRepos()
            repos = list
            devices = (try? await remote.devices()) ?? devices
            if let keep = keepSelection, list.contains(where: { $0.id == keep }) {
                selectedId = keep
            }
            if selectedId == 0 || !list.contains(where: { $0.id == selectedId }) {
                selectedId = list.first?.id ?? 0
            }
            errorText = ""
        } catch {
            errorText = "加载仓库失败：\(error.localizedDescription)"
        }
        await refreshCommitPreviews()
    }

    /// 读每个仓库最近的本地提交（repo 卡的 commit 行 + 「本地提交」计数）；git 调用丢到后台线程。
    @MainActor
    private func refreshCommitPreviews() async {
        var out: [Int64: [GitCommit]] = [:]
        for r in repos where !r.isMissing && !r.localPath.isEmpty {
            let path = r.localPath
            let list = await Task.detached(priority: .utility) {
                LocalGitService.log(root: path, limit: 100)
            }.value
            out[r.id] = list
        }
        repoCommits = out
    }

    /// 旧版「Git 审阅」的仓库在本地 SQLite（repos 表）；第一次进入代码模块时把有 local_path 的
    /// 仓库配置迁到服务端（只迁一次；若服务端已有仓库则不迁）。
    @MainActor
    private func migrateOldLocalReposIfNeeded() async {
        guard DB.shared.metaGet("code.migratedLocalRepos") != "1" else { return }
        guard repos.isEmpty else {
            DB.shared.metaSet("code.migratedLocalRepos", "1")
            return
        }
        let locals = store.repos.filter { !$0.localPath.isEmpty }
        let deviceId = remote.device.deviceId
        guard !locals.isEmpty, !deviceId.isEmpty else { return }
        var created = 0
        for r in locals {
            let n = r.name.isEmpty ? (r.localPath as NSString).lastPathComponent : r.name
            do {
                _ = try await remote.createCodeRepo(
                    name: n, projectId: nil, repoUrl: r.baseUrl,
                    defaultBranch: r.defaultBranch.isEmpty ? "main" : r.defaultBranch,
                    deviceId: deviceId, localPath: r.localPath, buildCmd: "")
                created += 1
            } catch {
                errorText = "旧仓库迁移失败（\(n)）：\(error.localizedDescription)"
            }
        }
        if created > 0 {
            await reload()
        }
        DB.shared.metaSet("code.migratedLocalRepos", "1")
    }

    private func select(_ r: RemoteCodeRepo) {
        if selectedId != r.id || ide != nil {
            selectedId = r.id
            ide = nil
        }
    }

    @MainActor
    private func onSelectionChanged(_ id: Int64) async {
        guard let r = repos.first(where: { $0.id == id }) else { return }
        await refreshLocal(r)
    }

    @MainActor
    private func refreshLocal(_ r: RemoteCodeRepo) async {
        guard r.status != "missing" else { return }
        // 不要 quiet：换仓库后必须把本地状态条里的改动数 / 分支文案也刷新掉，否则会残留上一个仓库的
        await localVM.refresh(repoItem(r))
    }

    private func repoItem(_ r: RemoteCodeRepo) -> RepoItem {
        var x = RepoItem()
        x.id = r.id
        x.name = r.name
        x.localPath = r.localPath
        x.defaultBranch = r.defaultBranch ?? ""
        x.baseUrl = r.repoUrl ?? ""
        x.lastSync = r.lastSyncAt ?? ""
        x.lastError = (r.status == "error") ? (r.lastSyncMessage ?? "") : ""
        return x
    }

    /// 状态胶囊条「拉取远端」：对选中仓库做本机 git pull（与 CodeGitReviewPane 里的拉取同一动作）。
    private func pullSelected() {
        guard let repo = selectedRepo else {
            flash("先选择一个仓库")
            return
        }
        guard !repo.isMissing else {
            flash("本地目录缺失：\(repo.localPath)")
            return
        }
        guard busy[repo.id] == nil, !localVM.busy else { return }
        Task {
            await localVM.pull(repoItem(repo))
            if !localVM.error.isEmpty {
                flash(localVM.error)
            } else if !localVM.notice.isEmpty {
                flash(localVM.notice)
            }
        }
    }

    private func flash(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            if toast == text { toast = nil }
        }
    }

    @MainActor
    private func runJob(_ repo: RemoteCodeRepo, _ kind: JobKind) async {
        guard busy[repo.id] == nil else { return }
        switch kind {
        case .sync: busy[repo.id] = "同步中（本机 fetch / 安全快进）…"
        case .build: busy[repo.id] = "编译中（本机执行，请稍候）…"
        case .ide: busy[repo.id] = "正在本机拉起 OpenIDEA…"
        }
        notice[repo.id] = ""
        defer { busy[repo.id] = nil }
        do {
            let dispatch: RemoteCodeDispatch
            switch kind {
            case .sync: dispatch = try await remote.syncCodeRepo(id: repo.id)
            case .build: dispatch = try await remote.buildCodeRepo(id: repo.id)
            case .ide: dispatch = try await remote.openCodeIDE(id: repo.id)
            }
            let outcome = await pollJob(dispatch.jobId)
            await reload(keepSelection: repo.id)
            if kind == .ide, outcome.ok {
                let obj = CodeJobResult.json(outcome.raw)
                if let urlStr = obj["url"] as? String, let url = URL(string: urlStr) {
                    ide = IDESession(url: url, repoId: repo.id, repoName: repo.name)
                    return
                }
            }
            notice[repo.id] = outcome.text
            if kind == .sync, let updated = repos.first(where: { $0.id == repo.id }) {
                await refreshLocal(updated)
            }
        } catch {
            notice[repo.id] = "失败：\(error.localizedDescription)"
        }
    }

    @MainActor
    private func pollJob(_ jobId: Int64) async -> (ok: Bool, text: String, raw: String) {
        var tries = 0
        while tries < 600 {
            if let job = try? await remote.codeJob(id: jobId) {
                if job.status == "succeeded" || job.status == "failed" {
                    let ok = job.status == "succeeded"
                    return (ok, CodeJobResult.summary(job.result), job.result ?? "")
                }
            }
            tries += 1
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
        return (false, "等待本机执行结果超时（稍后点「刷新」看最新状态）", "")
    }

    private func pickNewDirectory(_ repo: RemoteCodeRepo) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择新目录"
        panel.message = "选择新的本地仓库目录"
        if FileManager.default.fileExists(atPath: repo.localPath) {
            panel.directoryURL = URL(fileURLWithPath: repo.localPath)
        } else {
            panel.directoryURL = URL(fileURLWithPath: (repo.localPath as NSString).deletingLastPathComponent)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await relocate(repo, path: url.path) }
    }

    @MainActor
    private func relocate(_ repo: RemoteCodeRepo, path: String) async {
        notice[repo.id] = "已添加新目录，正在同步…"
        do {
            _ = try await remote.setCodeRepoDir(id: repo.id, deviceId: repo.deviceId, localPath: path)
            await reload(keepSelection: repo.id)
            if let updated = repos.first(where: { $0.id == repo.id }) {
                await runJob(updated, .sync)
            }
        } catch {
            notice[repo.id] = "换目录失败：\(error.localizedDescription)"
        }
    }

    @MainActor
    private func deleteRepo(_ repo: RemoteCodeRepo) async {
        do {
            try await remote.deleteCodeRepo(id: repo.id)
            if selectedId == repo.id {
                selectedId = 0
            }
            await reload()
        } catch {
            errorText = "删除失败：\(error.localizedDescription)"
        }
    }
}
