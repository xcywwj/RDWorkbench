import SwiftUI
import AppKit

// MARK: - 终端下方的 SFTP 文件面板
//
// 与终端同一套深色配色：列目录 / 进目录 / 上传 / 下载 / 新建文件夹。
// 上传下载走 /usr/bin/scp（与终端同一套认证），大文件不会把 UI 卡住。
// 支持从 Finder 直接拖文件进来上传。

/// 传输状态（@MainActor 类，供传输回调安全跨线程更新）
@MainActor
final class XferState: ObservableObject {
    @Published var active = false
    @Published var name = ""
    @Published var done: Int64 = 0
    @Published var total: Int64 = 0
    @Published var started = Date()

    /// 已拿到字节数才算确定进度；开头一瞬按不定处理，进度条不会卡成一条细线
    var determinate: Bool { total > 0 && done > 0 }
    var ratio: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(done) / Double(total))
    }
    var elapsed: Int { Int(Date().timeIntervalSince(started)) }

    func begin(_ name: String, total: Int64) {
        self.name = name
        self.done = 0
        self.total = total
        self.started = Date()
        self.active = true
    }
    func tick(_ bytes: Int64) { done = bytes }
    func finish() {
        active = false
        done = 0
        total = 0
    }
}

struct SFTPPanel: View {
    @EnvironmentObject var store: Store
    let server: ServerItem

    @State private var path = ""
    @State private var entries: [RemoteEntry] = []
    @State private var loading = false
    @State private var note = ""
    @State private var error = ""
    @State private var selected: String?
    @State private var editingPath = false
    @State private var pathInput = ""
    @State private var loaded = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var dropTargeted = false
    @State private var shimmer: CGFloat = -0.3
    @StateObject private var xfer = XferState()

    private let bg = Color(red: 0.043, green: 0.043, blue: 0.055)
    private let head = Color(red: 0.075, green: 0.075, blue: 0.086)
    private let line = Color(red: 0.153, green: 0.153, blue: 0.168)
    /// 主色（靛蓝）在深底上的亮阶：选中条 / 进度条 / 可下载态
    private let brand = Color(red: 0.60, green: 0.57, blue: 0.99)

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(line).frame(height: 1)
            columnHeader
            content
            footer
        }
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .stroke(dropTargeted ? brand.opacity(0.9) : line, lineWidth: dropTargeted ? 1.5 : 1)
        )
        .overlay(dropHint)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { $0.isFileURL }
            guard !files.isEmpty else { return false }
            Task { await runUpload(files) }
            return true
        } isTargeted: { t in
            dropTargeted = t
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            Task { await load(path.isEmpty ? "~" : path) }
        }
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("文件夹名", text: $newFolderName)
            Button("取消", role: .cancel) { newFolderName = "" }
            Button("创建") { Task { await createFolder() } }
        } message: {
            Text("在 \(path) 下创建")
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.badge.gearshape")
                .font(.system(size: 11))
                .foregroundStyle(Color(white: 0.55))
            Text("SFTP")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color(white: 0.62))

            pathArea

            Spacer(minLength: 6)

            chip("arrow.up", "上级", key: .upArrow) { Task { await goUp() } }
                .disabled(loading || path == "/")
            chip("arrow.clockwise", "刷新", key: "r") { Task { await load(path) } }
                .disabled(loading)
            chip("folder.badge.plus", "新建目录") {
                newFolderName = ""
                showNewFolder = true
            }
            .disabled(loading)
            chip("arrow.up.doc", "上传", key: "u") { upload() }
                .disabled(loading || xfer.active)
            chip("arrow.down.doc", "下载", key: "s", emphasized: selectedFile != nil) { download() }
                .disabled(loading || xfer.active || selectedFile == nil)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(head)
    }

    /// 路径区：面包屑（每段可点跳转）+ 末尾铅笔进输入态
    @ViewBuilder
    private var pathArea: some View {
        if editingPath {
            TextField("/var/log", text: $pathInput)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Color(white: 0.94))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Color(white: 0.11))
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .frame(minWidth: 150, maxWidth: 320)
                .onSubmit {
                    editingPath = false
                    let target = pathInput
                    Task { await load(target) }
                }
                .onExitCommand { editingPath = false }
        } else {
            HStack(spacing: 3) {
                ForEach(Array(crumbs.enumerated()), id: \.offset) { i, c in
                    if i > 0 {
                        Text("›")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color(white: 0.32))
                    }
                    Text(c.label)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(i == crumbs.count - 1 ? Color(white: 0.92) : Color(white: 0.66))
                        .lineLimit(1)
                        .onTapGesture {
                            guard let target = c.target else { return }
                            Task { await load(target) }
                        }
                }
                Button {
                    pathInput = path
                    editingPath = true
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Color(white: 0.48))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .help("直接输入远端路径")
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Color(white: 0.09))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .layoutPriority(1)
        }
    }

    /// 面包屑分段：首段是根，段数多时中间折叠成 …（不可点）
    private var crumbs: [(label: String, target: String?)] {
        guard !path.isEmpty else { return [("连接中…", nil)] }
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return [("/", "/")] }
        var items: [(String, String?)] = []
        func target(_ upTo: Int) -> String {
            "/" + parts[0...upTo].joined(separator: "/")
        }
        if parts.count <= 3 {
            for (i, p) in parts.enumerated() { items.append((p, target(i))) }
        } else {
            items.append((parts[0], target(0)))
            items.append(("…", nil))
            items.append((parts[parts.count - 2], target(parts.count - 2)))
            items.append((parts[parts.count - 1], target(parts.count - 1)))
        }
        return items
    }

    @ViewBuilder
    private func chip(_ icon: String, _ title: String,
                      key: KeyEquivalent? = nil,
                      emphasized: Bool = false,
                      _ action: @escaping () -> Void) -> some View {
        let base = Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 9.5, weight: .semibold))
                Text(title).font(.system(size: 10.5))
            }
            .foregroundStyle(emphasized ? brand : Color(white: 0.78))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(emphasized ? brand.opacity(0.16) : Color(white: 0.13))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(emphasized ? brand.opacity(0.65) : .clear, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)

        if let key {
            base.keyboardShortcut(key, modifiers: .command)
        } else {
            base
        }
    }

    // MARK: 列头

    private var columnHeader: some View {
        HStack(spacing: 8) {
            Text("名称")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("大小").frame(width: 62, alignment: .trailing)
            Text("修改时间").frame(width: 112, alignment: .trailing)
            Text("权限").frame(width: 82, alignment: .trailing)
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(Color(white: 0.36))
        .padding(.horizontal, 12)
        .padding(.leading, 22)
        .frame(height: 20)
        .background(Color(white: 0.062))
    }

    // MARK: 拖拽提示

    @ViewBuilder
    private var dropHint: some View {
        if dropTargeted {
            VStack(spacing: 6) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(brand)
                Text("松开上传到 \(path)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color(white: 0.86))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.043, green: 0.043, blue: 0.055).opacity(0.88))
            .allowsHitTesting(false)
        }
    }

    // MARK: 列表

    private var selectedFile: RemoteEntry? {
        guard let s = selected else { return nil }
        return entries.first { $0.name == s && !$0.isDir }
    }

    private var content: some View {
        ZStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { e in
                        row(e)
                    }
                    if entries.isEmpty && !loading {
                        Text("（空目录）")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color(white: 0.42))
                            .padding(.top, 18)
                    }
                }
                .padding(.vertical, 4)
            }

            if loading {
                ProgressView().controlSize(.small).padding(6)
                    .background(Color(white: 0.1).opacity(0.9))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ e: RemoteEntry) -> some View {
        let isSelected = selected == e.name
        return HStack(spacing: 8) {
            Image(systemName: e.isDir ? "folder.fill" : (e.isLink ? "link" : "doc.text"))
                .font(.system(size: 10))
                .foregroundStyle(e.isDir ? Color(red: 0.42, green: 0.66, blue: 1) : Color(white: 0.55))
                .frame(width: 14)
            Text(e.name)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Color(white: isSelected ? 1 : 0.9))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(e.sizeText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Color(white: isSelected ? 0.72 : 0.45))
                .frame(width: 62, alignment: .trailing)
            Text(e.modified)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Color(white: isSelected ? 0.68 : 0.42))
                .frame(width: 112, alignment: .trailing)
            Text(e.perms)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Color(white: isSelected ? 0.6 : 0.34))
                .frame(width: 82, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: 22)
        .background(isSelected ? brand.opacity(0.26) : Color.clear)
        .overlay(alignment: .leading) {
            if isSelected {
                Rectangle().fill(brand).frame(width: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if e.isDir {
                Task { await load(join(path, e.name)) }
            } else {
                selected = e.name
                download()
            }
        }
        .onTapGesture { selected = e.name }
        .contextMenu {
            if e.isDir {
                Button("进入目录") { Task { await load(join(path, e.name)) } }
            } else {
                Button("下载到本机…") { selected = e.name; download() }
            }
            Button("复制路径") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(join(path, e.name), forType: .string)
            }
        }
    }

    // MARK: 底栏

    private var footer: some View {
        VStack(spacing: 0) {
            if xfer.active {
                progressLine
            }
            HStack(spacing: 8) {
                if !error.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9))
                        .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.42))
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.52))
                        .lineLimit(1)
                } else if xfer.active {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        Text(transferText)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color(white: 0.7))
                            .lineLimit(1)
                    }
                } else if !note.isEmpty {
                    Text(note).font(.system(size: 10)).foregroundStyle(Color(white: 0.52)).lineLimit(1)
                } else {
                    Text("\(entries.count) 项 · 双击目录进入，双击文件下载 · 可直接拖文件进来上传")
                        .font(.system(size: 10)).foregroundStyle(Color(white: 0.38)).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("scp")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(Color(white: 0.3))
            }
            .padding(.horizontal, 12)
            .frame(height: 24)
        }
        .background(head)
        .overlay(Rectangle().fill(line).frame(height: 1), alignment: .top)
    }

    private var transferText: String {
        let head = xfer.total > 0
            ? "\(xfer.name) · \(bytesText(xfer.done)) / \(bytesText(xfer.total)) · \(Int(xfer.ratio * 100))%"
            : "\(xfer.name) · \(bytesText(xfer.done))"
        return head + " · \(xfer.elapsed)s"
    }

    private var progressLine: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color(white: 0.16))
                if xfer.determinate {
                    Rectangle()
                        .fill(brand)
                        .frame(width: max(2, geo.size.width * xfer.ratio))
                } else {
                    Rectangle()
                        .fill(brand)
                        .frame(width: geo.size.width * 0.26)
                        .offset(x: shimmer * geo.size.width)
                }
            }
        }
        .frame(height: 2)
        .onAppear {
            shimmer = -0.26
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                shimmer = 1.0
            }
        }
    }

    // MARK: 动作

    private func load(_ target: String) async {
        loading = true
        error = ""
        note = ""
        do {
            let r = try await ServerSFTP.list(server, path: target.isEmpty ? "~" : target)
            path = r.path
            entries = r.entries
            selected = nil
            note = "\(r.entries.count) 项"
        } catch {
            self.error = ServerSFTP.errorText(error)
        }
        loading = false
    }

    private func goUp() async {
        guard path != "/" else { return }
        let parent = (path as NSString).deletingLastPathComponent
        await load(parent.isEmpty ? "/" : parent)
    }

    private func createFolder() async {
        let name = newFolderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        error = ""
        do {
            try await ServerSFTP.makeDir(server, path: join(path, name))
            note = "已创建 \(name)"
            await load(path)
        } catch {
            self.error = ServerSFTP.errorText(error)
        }
    }

    private func upload() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "上传到 \(path)"
        panel.message = "选择要上传到 \(server.name) 的文件或目录"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        guard !urls.isEmpty else { return }
        Task { await runUpload(urls) }
    }

    private func runUpload(_ urls: [URL]) async {
        var done = 0
        for u in urls {
            error = ""
            // scp 上传拿不到字节流，用不定进度条 + 文件名
            xfer.begin("上传 \(u.lastPathComponent)", total: 0)
            do {
                let bytes = try await ServerSFTP.upload(server, local: u, toRemoteDir: path)
                done += 1
                note = "已上传 \(u.lastPathComponent)（\(bytesText(bytes))）"
            } catch {
                self.error = "\(u.lastPathComponent)：" + ServerSFTP.errorText(error)
                break
            }
        }
        xfer.finish()
        if done > 0 { await load(path) }
    }

    private func download() {
        guard let f = selectedFile else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = f.name
        panel.prompt = "下载"
        panel.message = "从 \(server.name) 下载到本机"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        let remote = join(path, f.name)
        Task {
            error = ""
            xfer.begin("下载 \(f.name)", total: f.size)
            let state = xfer
            do {
                // 大文件能拿到真实进度：轮询本地落盘大小
                let bytes = try await ServerSFTP.download(server, remote: remote, to: dest, total: f.size) { written in
                    Task { @MainActor in state.tick(written) }
                }
                note = "已下载到 \(dest.lastPathComponent)（\(bytesText(bytes))）"
            } catch {
                self.error = ServerSFTP.errorText(error)
            }
            xfer.finish()
        }
    }

    private func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }

    private func bytesText(_ n: Int64) -> String {
        let units = ["B", "K", "M", "G"]
        var v = Double(n), i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return i == 0 ? "\(n) B" : String(format: "%.1f %@", v, units[i])
    }
}

extension ServerSFTP {
    /// 去掉 ssh 横幅等噪音，只留一句人话
    static func errorText(_ e: Error) -> String {
        let raw = (e as? LocalizedError)?.errorDescription ?? e.localizedDescription
        let lines = raw.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains("Authorized users only") && !$0.hasPrefix("debug") }
        return lines.last ?? "操作失败"
    }
}
