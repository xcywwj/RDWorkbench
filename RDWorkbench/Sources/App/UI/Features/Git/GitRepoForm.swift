import SwiftUI
import AppKit

// 仓库表单：添加 / 编辑 Git 仓库。
//   · 本机文件夹（推荐）：选目录后立刻校验是否在 Git 管理下，保存时再校验一次；
//     文件夹不存在 / 为空 / 没有 .git / 裸仓库 一律拒绝保存，并在表单里说明原因。
//   · 远端仓库：Gitea / GitHub 风格接口，支持测试连接与「从账号导入」批量选仓。
// 数据来源：Store.repos、LocalGitService.probe、GitService（meta / listUserRepos）。
// 维护注意：
//   · 本地路径保存的是 `git rev-parse --show-toplevel` 的根目录，选到子目录会自动上提；
//   · 保存按钮是异步的（要跑 git 探测），校验没过绝不能关表单 —— onCancel 只在成功后调用；
//   · 粘贴完整 clone 地址自动拆 owner/repo（autoParse 依赖 owner/repoName 的 onChange，不能省）。

// MARK: - 仓库表单

struct RepoForm: View {
    @Binding var item: RepoItem
    let onSave: (RepoItem) -> Void
    let onCancel: () -> Void
    @EnvironmentObject var store: Store

    @State private var mode = "local"          // local / remote
    @State private var name = ""
    @State private var localPath = ""
    @State private var baseUrl = ""
    @State private var owner = ""
    @State private var repoName = ""
    @State private var authType = "token"
    @State private var token = ""     // 不预填任何令牌：从「从账号导入」或用户自己粘贴
    @State private var username = ""
    @State private var password = ""
    @State private var testing = false
    @State private var saving = false
    @State private var testResult = ""
    @State private var probeOK = false
    @State private var importable: [[String: Any]] = []
    @State private var showImport = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.id == 0 ? "添加仓库" : "编辑仓库").font(DSFont.h3)
                Spacer()
                Picker("", selection: $mode) {
                    Text("本机文件夹").tag("local")
                    Text("远端仓库").tag("remote")
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
                .disabled(saving)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if mode == "local" {
                        localFields
                    } else {
                        remoteFields
                    }
                    if !testResult.isEmpty {
                        Text(testResult)
                            .font(.system(size: 12))
                            .foregroundStyle(probeOK || testResult.hasPrefix("✅") ? DSColor.successText : DSColor.dangerText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }
            Divider()
            HStack {
                if mode == "remote" {
                    Button("从账号导入") { Task { await loadUserRepos() } }
                }
                Button("取消") { onCancel() }.buttonStyle(.dsSecondary).keyboardShortcut(.cancelAction)
                Spacer()
                if mode == "remote" {
                    Button(testing ? "测试中…" : "测试连接") { Task { await test() } }.disabled(testing)
                }
                Button(saving ? "校验中…" : (item.id == 0 ? "保存" : "更新")) {
                    Task { await save() }
                }
                .buttonStyle(.dsPrimary)
                .disabled(saving)
            }
            .padding(20)
        }
        .frame(width: 600, height: 540)
        .background(DSColor.surface)
        .sheet(isPresented: $showImport) {
            ImportSheet(repos: importable) { picks in
                for pick in picks {
                    var r = RepoItem()
                    r.baseUrl = baseUrl; r.authType = authType; r.token = token; r.username = username; r.password = password
                    store.saveRepo(r.merging(pick))
                }
                showImport = false
                onCancel()
            } onCancel: { showImport = false }
        }
        .onAppear(perform: applyPrefill)
        .onChange(of: owner) { _ in autoParse() }
        .onChange(of: repoName) { _ in autoParse() }
    }

    // MARK: 本地字段

    private var localFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            FormRow("显示名称") {
                TextField("默认用文件夹名", text: $name).wbTextField()
            }
            FormRowVertical("仓库文件夹") {
                HStack(spacing: 8) {
                    TextField("选择或粘贴一个已在 Git 管理下的文件夹", text: $localPath)
                        .wbTextField()
                    Button("选择…") { pickFolder() }
                        .buttonStyle(.dsSecondary)
                    Button("检查") { Task { await validate(showResult: true) } }
                        .buttonStyle(.dsSecondary)
                        .disabled(localPath.isEmpty)
                }
            }
            Text("保存时会再次检查：文件夹必须存在、不为空，并且能找到 .git 仓库。选到仓库子目录会自动使用仓库根目录。")
                .font(.system(size: 11.5))
                .foregroundStyle(DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "选择仓库文件夹"
        panel.message = "选择一个已经在 Git 管理下的项目文件夹"
        if panel.runModal() == .OK, let url = panel.url {
            localPath = url.path
            if name.trimmingCharacters(in: .whitespaces).isEmpty {
                name = url.lastPathComponent
            }
            Task { await validate(showResult: true) }
        }
    }

    /// 探测本机文件夹；失败时把 git 给的拒绝原因原样展示
    @discardableResult
    private func validate(showResult: Bool) async -> LocalRepoProbe? {
        let path = localPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            if showResult { testResult = "❌ 请先选择仓库文件夹"; probeOK = false }
            return nil
        }
        saving = true
        let result: Result<LocalRepoProbe, Error> = await Task.detached {
            do { return .success(try LocalGitService.probe(path: path)) }
            catch { return .failure(error) }
        }.value
        saving = false
        switch result {
        case .success(let probe):
            if let dup = store.repos.first(where: { $0.localPath == probe.root && $0.id != item.id }) {
                probeOK = false
                testResult = "❌ 该文件夹已经添加过了（\(dup.name)）"
                return nil
            }
            probeOK = true
            testResult = "✅ 已连接 Git：\(probe.root)（当前分支 \(probe.branch)，\(probe.commitCount) 次提交）"
            return probe
        case .failure(let error):
            probeOK = false
            testResult = "❌ \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: 远端字段

    private var remoteFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            FormRow("显示名称") { TextField("如：仙侠项目", text: $name).wbTextField() }
            FormRow("服务地址") { TextField("http://host:port", text: $baseUrl).wbTextField() }
            FormRow("仓库路径") {
                HStack {
                    TextField("owner", text: $owner).wbTextField()
                    Text("/").foregroundStyle(DSColor.textTertiary)
                    TextField("repo", text: $repoName).wbTextField()
                }
            }
            FormRow("认证方式") {
                Picker("", selection: $authType) {
                    Text("访问令牌").tag("token")
                    Text("账号密码").tag("basic")
                }.pickerStyle(.segmented)
            }
            if authType == "token" {
                FormRowVertical("访问令牌（优先推荐，只读令牌即可）") {
                    SecureField("token", text: $token).wbTextField()
                }
            } else {
                FormRow("账号") { TextField("", text: $username).wbTextField() }
                FormRow("密码") { SecureField("", text: $password).wbTextField() }
            }
            Text("提示：支持 C 粘贴完整 clone 地址自动拆分为 owner/repo；令牌仅保存在本机数据库，建议用只读令牌。")
                .font(.system(size: 11.5)).foregroundStyle(DSColor.textTertiary)
        }
    }

    private var previewRepo: RepoItem {
        RepoItem(baseUrl: baseUrl, owner: owner, repoName: repoName, authType: authType,
                 token: token, username: username, password: password)
    }

    private func test() async {
        testing = true
        testResult = "正在连接…"
        do {
            let m = try await GitService.meta(previewRepo)
            await MainActor.run { testResult = "✅ 连接成功：\(m.fullName)（默认分支 \(m.defaultBranch)）"; testing = false }
        } catch {
            await MainActor.run { testResult = "❌ \(error.localizedDescription)"; testing = false }
        }
    }

    private func loadUserRepos() async {
        do {
            let list = try await GitService.listUserRepos(repo: previewRepo)
            await MainActor.run {
                importable = list
                if list.isEmpty { testResult = "该账号下没有可见仓库" }
                showImport = !list.isEmpty
            }
        } catch {
            await MainActor.run { testResult = "❌ \(error.localizedDescription)" }
        }
    }

    // MARK: 保存

    private func save() async {
        if mode == "remote" {
            var r = item
            r.localPath = ""
            r.name = name.isEmpty ? "\(owner)/\(repoName)" : name
            r.baseUrl = baseUrl; r.owner = owner; r.repoName = repoName
            r.authType = authType; r.token = token; r.username = username; r.password = password
            onSave(r); onCancel()
            return
        }

        // 本地仓库：保存前必须校验通过；没过就不关表单，把原因留在 testResult 里
        guard let probe = await validate(showResult: true) else { return }
        var r = item
        r.localPath = probe.root
        r.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? probe.name : name
        r.baseUrl = ""; r.owner = ""; r.repoName = ""
        r.defaultBranch = probe.branch
        r.authType = "token"; r.token = ""; r.username = ""; r.password = ""
        r.lastError = ""; r.enabled = 1
        onSave(r); onCancel()
    }

    // MARK: 预填 / 解析

    private func autoParse() {
        var source = ""
        if owner.contains("://") { source = owner }
        else if repoName.contains("://") { source = repoName }
        if !source.isEmpty {
            let cleaned = source.replacingOccurrences(of: ".git", with: "")
            if let url = URL(string: cleaned), url.host != nil {
                let comps = url.pathComponents.filter { $0 != "/" }
                if comps.count >= 2 {
                    owner = comps[comps.count - 2]
                    repoName = comps[comps.count - 1]
                    if let scheme = url.scheme, let host = url.host {
                        baseUrl = "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
                    }
                }
            }
        }
        if repoName.hasSuffix(".git") { repoName = String(repoName.dropLast(4)) }
    }

    private func applyPrefill() {
        mode = item.isLocal ? "local" : (item.id == 0 ? "local" : "remote")
        guard item.id != 0 else { return }
        name = item.name; localPath = item.localPath
        baseUrl = item.baseUrl; owner = item.owner; repoName = item.repoName
        authType = item.authType; token = item.token; username = item.username; password = item.password
        if item.isLocal { Task { await validate(showResult: false) } }
    }
}

extension RepoItem {
    func merging(_ dict: [String: Any]) -> RepoItem {
        var copy = self
        copy.repoName = dict["name"] as? String ?? copy.repoName
        if let o = (dict["owner"] as? [String: Any])?["login"] as? String { copy.owner = o }
        if let full = dict["full_name"] as? String { copy.name = full }
        return copy
    }
}

struct ImportSheet: View {
    let repos: [[String: Any]]
    let onImport: ([[String: Any]]) -> Void
    let onCancel: () -> Void
    @State private var selected: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            Text("选择要添加的仓库").font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading).padding(18)
            Divider()
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(repos.indices, id: \.self) { i in
                        let full = repos[i]["full_name"] as? String ?? "未知仓库"
                        HStack {
                            Image(systemName: selected.contains(full) ? "checkmark.square.fill" : "square")
                                .foregroundStyle(selected.contains(full) ? DSColor.primary : DSColor.textTertiary)
                            Text(full).font(.system(size: 12.5))
                            Spacer()
                            Text(repos[i]["language"] as? String ?? "").font(.system(size: 11)).foregroundStyle(DSColor.textTertiary)
                        }
                        .padding(.vertical, 6).padding(.horizontal, 16)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selected.contains(full) { selected.remove(full) } else { selected.insert(full) }
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            Divider()
            HStack {
                Button("取消") { onCancel() }.buttonStyle(.dsSecondary).keyboardShortcut(.cancelAction)
                Spacer()
                Button("导入选中 \(selected.count) 个") {
                    let picked = repos.filter { selected.contains($0["full_name"] as? String ?? "") }
                    onImport(picked)
                }
                .buttonStyle(.dsPrimary)
            }
            .padding(18)
        }
        .frame(width: 520, height: 520)
        .background(DSColor.surface)
    }
}
