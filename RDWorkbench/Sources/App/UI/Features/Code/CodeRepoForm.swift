import SwiftUI
import AppKit

// 代码仓库表单（新增 / 编辑）。
// 配置存服务端 /api/v1/code/repos；本地目录是本机路径，git / 编译由本机 DeviceExecutor 执行。
struct CodeRepoForm: View {
    @EnvironmentObject var remote: RemoteSession
    @EnvironmentObject var store: Store

    let repo: RemoteCodeRepo?
    let devices: [RemoteDeviceInfo]
    let localDeviceId: String
    let onClose: () -> Void
    let onSaved: (RemoteCodeRepo) -> Void

    @State private var name: String
    @State private var projectId: Int64
    @State private var deviceId: String
    @State private var localPath: String
    @State private var repoUrl: String
    @State private var defaultBranch: String
    @State private var buildCmd: String
    @State private var saving = false
    @State private var errorText = ""
    @State private var probeText = ""
    @State private var probeOK = true

    init(repo: RemoteCodeRepo?, devices: [RemoteDeviceInfo], localDeviceId: String,
         onClose: @escaping () -> Void, onSaved: @escaping (RemoteCodeRepo) -> Void) {
        self.repo = repo
        self.devices = devices
        self.localDeviceId = localDeviceId
        self.onClose = onClose
        self.onSaved = onSaved
        let r = repo
        _name = State(initialValue: r?.name ?? "")
        _projectId = State(initialValue: r?.projectId ?? 0)
        _deviceId = State(initialValue: r?.deviceId ?? localDeviceId)
        _localPath = State(initialValue: r?.localPath ?? "")
        _repoUrl = State(initialValue: r?.repoUrl ?? "")
        let b = r?.defaultBranch ?? ""
        _defaultBranch = State(initialValue: b.isEmpty ? "main" : b)
        _buildCmd = State(initialValue: r?.buildCmd ?? "")
    }

    private var deviceOptions: [String] {
        var ids: [String] = []
        for d in devices where !ids.contains(d.deviceId) { ids.append(d.deviceId) }
        if !localDeviceId.isEmpty && !ids.contains(localDeviceId) { ids.insert(localDeviceId, at: 0) }
        if let cur = repo?.deviceId, !cur.isEmpty, !ids.contains(cur) { ids.append(cur) }
        if !deviceId.isEmpty && !ids.contains(deviceId) { ids.append(deviceId) }
        return ids
    }

    private func deviceLabel(_ id: String) -> String {
        if let d = devices.first(where: { $0.deviceId == id }) {
            return "\(d.displayName)\(d.isOnline ? " · 在线" : " · 离线")"
        }
        if id == localDeviceId { return "本机（\(id)）" }
        return id
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(repo == nil ? "新增代码仓库" : "编辑代码仓库").font(DSFont.h3)
                Spacer()
                Text("配置存服务端 · Git/编译在本机执行").font(DSFont.caption).foregroundStyle(DSColor.textMuted)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    fieldLabel("名称")
                    TextField("如：工作站", text: $name).textFieldStyle(.plain).dsField()

                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("归属项目")
                            Picker("", selection: $projectId) {
                                Text("未归属项目").tag(Int64(0))
                                ForEach(store.projects, id: \.id) { p in
                                    Text(p.name).tag(p.id)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("执行设备")
                            Picker("", selection: $deviceId) {
                                if deviceId.isEmpty { Text("请选择设备").tag("") }
                                ForEach(deviceOptions, id: \.self) { id in
                                    Text(deviceLabel(id)).tag(id)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    fieldLabel("本地目录（绝对路径）")
                    HStack(spacing: 8) {
                        TextField("/Users/…/项目目录", text: $localPath)
                            .textFieldStyle(.plain).dsField()
                            .onSubmit { Task { await runProbe() } }
                        Button("选择目录…") { pickDirectory() }
                            .buttonStyle(.dsSecondary)
                    }
                    if !probeText.isEmpty {
                        Text(probeText)
                            .font(DSFont.caption)
                            .foregroundStyle(probeOK ? DSColor.successText : DSColor.dangerText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("换目录也可以直接改这里，或在仓库页「本地目录缺失」时点「选择新目录」。")
                        .font(DSFont.caption).foregroundStyle(DSColor.textMuted)

                    fieldLabel("仓库地址（可选）")
                    TextField("https://… 或 git@…", text: $repoUrl).textFieldStyle(.plain).dsField()

                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("默认分支")
                            TextField("main", text: $defaultBranch).textFieldStyle(.plain).dsField()
                        }
                        .frame(width: 180)
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("编译命令（可选）")
                            TextField("如：cd workbench-server && mvn -q -DskipTests compile", text: $buildCmd)
                                .textFieldStyle(.plain).dsField()
                        }
                    }
                    Text("编译命令在本机由 /bin/zsh -lc 在该目录执行；首次执行会在 Mac 上弹窗确认一次。")
                        .font(DSFont.caption).foregroundStyle(DSColor.textMuted)

                    if !errorText.isEmpty {
                        Text(errorText)
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.dangerText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }
            Divider()
            HStack(spacing: 10) {
                Button("取消") { onClose() }
                    .buttonStyle(.dsSecondary)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(saving ? "保存中…" : (repo == nil ? "创建" : "保存")) {
                    Task { await save() }
                }
                .buttonStyle(.dsPrimary)
                .disabled(saving)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 620, height: 640)
        .onAppear {
            if name.isEmpty, !localPath.isEmpty {
                // 新表单带了路径时补默认名
                name = (localPath as NSString).lastPathComponent
            }
            if !localPath.isEmpty { Task { await runProbe() } }
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(DSFont.captionStrong).foregroundStyle(DSColor.textSecondary)
    }

    private func pickDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择目录"
        panel.message = "选择本地仓库目录（Git 仓库根目录）"
        if localPath.hasPrefix("/"), FileManager.default.fileExists(atPath: localPath) {
            panel.directoryURL = URL(fileURLWithPath: localPath)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        localPath = url.path
        if name.isEmpty { name = url.lastPathComponent }
        Task { await runProbe() }
    }

    @MainActor
    private func runProbe() {
        let path = localPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.hasPrefix("/") else { probeText = ""; probeOK = true; return }
        guard deviceId.isEmpty || deviceId == localDeviceId else {
            probeText = "目录在设备 \(deviceId) 上，本机不校验"
            probeOK = true
            return
        }
        Task {
            let result: Result<LocalRepoProbe, Error> = await Task.detached {
                do { return .success(try LocalGitService.probe(path: path)) }
                catch { return .failure(error) }
            }.value
            switch result {
            case .success(let p):
                probeOK = true
                probeText = "✓ Git 仓库（\(p.branch)，\(p.changedCount) 个改动，提交 \(p.commitCount) 个）"
            case .failure(let e):
                probeOK = false
                probeText = "不是可用的 Git 仓库：\(e.localizedDescription)"
            }
        }
    }

    @MainActor
    private func save() async {
        errorText = ""
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = localPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let did = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = defaultBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { errorText = "请填仓库名称"; return }
        guard !did.isEmpty else { errorText = "请选择执行设备"; return }
        guard path.hasPrefix("/") else { errorText = "本地目录必须是绝对路径（以 / 开头）"; return }
        saving = true
        defer { saving = false }
        do {
            let saved: RemoteCodeRepo
            if let repo {
                saved = try await remote.updateCodeRepo(
                    id: repo.id, name: n, projectId: projectId == 0 ? nil : projectId,
                    repoUrl: repoUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                    defaultBranch: branch.isEmpty ? "main" : branch, deviceId: did,
                    localPath: path, buildCmd: buildCmd.trimmingCharacters(in: .whitespacesAndNewlines),
                    version: repo.version)
            } else {
                saved = try await remote.createCodeRepo(
                    name: n, projectId: projectId == 0 ? nil : projectId,
                    repoUrl: repoUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                    defaultBranch: branch.isEmpty ? "main" : branch, deviceId: did,
                    localPath: path, buildCmd: buildCmd.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            onSaved(saved)
            onClose()
        } catch {
            errorText = "保存失败：\(error.localizedDescription)"
        }
    }
}
