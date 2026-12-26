import SwiftUI

// 运维中心列表页（v3「Atmosphere」）：服务器清单、状态筛选与连接测试，从这里进「终端 / AI 运维」控制台。
// 数据来源：Store.servers（本机 SQLite 清单）与 SSHClient.testConnect（只有手动测试才连一次）。
// 维护注意：这是本机主动连接，没有常驻探针，服务器状态不会自己变，打开页面不发起任何网络请求。
//          --ops-server=xxx 启动参数会直接进对应服务器的控制台，自动化验收在用，别删。

// MARK: - 运维中心（服务器列表）
//
// 视觉：子页面视觉稿 P08 → status-rail（lead「运维中心」+ 在线/连接中/离线）＋ 玻璃面板
//       「服务器列表」（面板头右侧：连接状态文案 + 筛选 + 搜索）＋ 白卡 server 行。

struct OpsCenterView: View {
    @EnvironmentObject var store: Store
    @State private var selected: ServerItem?
    @State private var filter = "全部"
    @State private var keyword = ""
    @State private var showForm = false
    @State private var editing = ServerItem()
    @State private var testing = false
    @State private var testingIds: Set<Int64> = []
    @State private var testingName = ""
    @State private var focusedId: Int64 = 0
    @State private var toast = ""
    @State private var openInTerminal = false

    private let filters = ["全部", "可连接", "连接失败", "未测试"]

    private var filtered: [ServerItem] {
        var list = store.servers
        switch filter {
        case "可连接": list = list.filter { $0.status == "可连接" }
        case "连接失败": list = list.filter { $0.status == "连接失败" }
        case "未测试": list = list.filter { $0.status == "未测试" || $0.status == "未知" }
        default: break
        }
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        if !kw.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(kw)
                || $0.host.localizedCaseInsensitiveContains(kw)
                || $0.user.localizedCaseInsensitiveContains(kw)
                || $0.tags.localizedCaseInsensitiveContains(kw)
            }
        }
        return list
    }

    private var countOn: Int {
        store.servers.filter { $0.status == "可连接" && !testingIds.contains($0.id) }.count
    }
    private var countTesting: Int { testingIds.count }
    private var countOffline: Int { max(0, store.servers.count - countOn - countTesting) }

    private var latestCheck: String? {
        store.servers.map { $0.lastCheck }.filter { !$0.isEmpty }.max()
    }

    var body: some View {
        Group {
            if let s = selected {
                ServerConsoleView(server: s, startTab: openInTerminal ? .terminal : nil) {
                    selected = nil
                    openInTerminal = false
                }
            } else {
                listView
            }
        }
        // 自动化验收：--ops-server=77 直接进这台服务器的控制台
        .task {
            guard selected == nil else { return }
            let arg = CommandLine.arguments.first { $0.hasPrefix("--ops-server") } ?? ""
            let name = arg.split(separator: "=", maxSplits: 1).last.map(String.init) ?? ""
            guard !name.isEmpty else { return }
            if let s = store.servers.first(where: { $0.name == name || $0.host == name }) {
                selected = s
            }
        }
    }

    // MARK: 列表页

    private var listView: some View {
        V3Page {
            statusRail
            V3Panel(fill: true) {
                VStack(spacing: 0) {
                    listHeader
                    Rectangle().fill(V3Color.line).frame(height: 1)
                    if filtered.isEmpty {
                        emptyState
                    } else {
                        serverList
                    }
                }
            }
        }
        .sheet(isPresented: $showForm) {
            ServerFormSheet(item: $editing) { saved in
                store.saveServer(saved)
                showForm = false
                flash(saved.id == 0 ? "已添加 \(saved.name)" : "已保存 \(saved.name)")
            } onCancel: {
                showForm = false
            }
            .id("server-form-\(editing.id)")
        }
    }

    private var statusRail: some View {
        V3StatusRail {
            V3LeadPill("运维中心")
            V3Pill("在线", count: "\(countOn)", dot: V3Color.success)
            V3Pill("连接中", count: "\(countTesting)")
            V3Pill("离线", count: "\(countOffline)")
            Spacer()
            V3IconButton("bolt.horizontal.circle") { testAll() }
                .help(testing ? "正在测试连接…" : "测试全部连接")
                .disabled(testing || store.servers.isEmpty)
            V3Button("新增服务器", kind: .secondary) {
                editing = ServerItem()
                showForm = true
            }
            V3Button("打开终端", systemName: "terminal", kind: .primary) {
                openTerminal()
            }
        }
    }

    // MARK: 面板头（服务器列表 + 连接状态 + 筛选 / 搜索）

    private var listHeader: some View {
        HStack(spacing: 12) {
            Text("服务器列表")
                .font(V3Font.h2)
                .foregroundStyle(V3Color.text)
            connState
            Spacer(minLength: 8)
            V3SegmentedControl(options: filters, selection: $filter) { $0 }
            searchField
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 50)
    }

    @ViewBuilder
    private var connState: some View {
        if testing || !testingIds.isEmpty {
            HStack(spacing: 7) {
                ProgressView().controlSize(.mini)
                Text(testingLabel)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.info)
                    .lineLimit(1)
            }
        } else if !toast.isEmpty {
            Text(toast)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
                .lineLimit(1)
        } else if let latest = latestCheck {
            Text("上次连接 \(DateUtil.relative(latest))")
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
                .lineLimit(1)
        } else {
            Text("尚未测试连接")
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
                .lineLimit(1)
        }
    }

    private var testingLabel: String {
        if !testingName.isEmpty { return "正在连接 \(testingName)" }
        if testingIds.count == 1, let s = store.servers.first(where: { testingIds.contains($0.id) }) {
            return "正在连接 \(s.name)"
        }
        return "正在测试全部服务器…"
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(V3Color.text3)
            TextField("搜索名称 / IP / 用户 / 标签", text: $keyword)
                .textFieldStyle(.plain)
                .font(V3Font.label)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .frame(width: 210)
        .background(V3Color.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1)
        )
    }

    // MARK: 列表

    private var serverList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 10) {
                ForEach(filtered) { s in
                    OpsServerRow(
                        server: s,
                        isFocused: focusedId == s.id,
                        isTesting: testingIds.contains(s.id),
                        onFocus: { focusedId = s.id },
                        onOpen: { openConsole(s) },
                        onEdit: { editing = s; showForm = true },
                        onTest: { test(s) },
                        onDelete: {
                            store.deleteServer(s.id)
                            flash("已删除 \(s.name)")
                        }
                    )
                }
            }
            .padding(16)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            V3EmptyHint(
                text: store.servers.isEmpty ? "还没有服务器" : "当前筛选下没有服务器",
                detail: store.servers.isEmpty ? "点右上角「新增服务器」接入一台" : "换个筛选条件或清空搜索关键词试试"
            )
            if store.servers.isEmpty {
                V3Button("新增服务器", systemName: "plus", kind: .primary) {
                    editing = ServerItem()
                    showForm = true
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: 动作

    private func flash(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            if toast == text { toast = "" }
        }
    }

    private func openConsole(_ s: ServerItem) {
        openInTerminal = false
        focusedId = s.id
        selected = s
    }

    /// status-rail 的「打开终端」：优先当前选中的服务器，其次第一台可连接的，再其次清单第一台。
    private func openTerminal() {
        let target = store.servers.first(where: { $0.id == focusedId })
            ?? store.servers.first(where: { $0.status == "可连接" })
            ?? store.servers.first
        guard let s = target else {
            flash("还没有服务器，先新增一台")
            return
        }
        openInTerminal = true
        focusedId = s.id
        selected = s
    }

    private func testAll() {
        guard !store.servers.isEmpty else { return }
        testing = true
        testingIds = Set(store.servers.map { $0.id })
        Task {
            for s in store.servers {
                testingName = s.name
                let status = await SSHClient.testConnect(s)
                store.updateServerStatus(s.id, status)
                testingIds.remove(s.id)
            }
            testingName = ""
            testing = false
            flash("测试完成 \(DateUtil.now())")
        }
    }

    private func test(_ s: ServerItem) {
        testingIds.insert(s.id)
        testingName = s.name
        Task {
            let status = await SSHClient.testConnect(s)
            store.updateServerStatus(s.id, status)
            testingIds.remove(s.id)
            if testingIds.isEmpty { testingName = "" }
            flash("\(s.name)：\(status)")
        }
    }
}

// MARK: - 列表行（server 白卡）

struct OpsServerRow: View {
    let server: ServerItem
    let isFocused: Bool
    let isTesting: Bool
    let onFocus: () -> Void
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onTest: () -> Void
    let onDelete: () -> Void

    /// 显示用状态（兼容老库里的探针式取值）：标签 / 副标题状态说明 / 标签语义色。
    private var visual: (label: String, detail: String, tone: V3Tag.Tone) {
        if isTesting { return ("连接中", "主动连接中", .doing) }
        switch server.status {
        case "可连接", "运行中": return ("在线", "已连接", .done)
        case "连接失败", "离线", "告警": return ("离线", "最近一次连接失败", .neutral)
        default: return ("未测试", "本机未主动连接", .neutral)
        }
    }

    private var iconBackground: Color {
        if isTesting { return V3Color.infoBg }
        switch server.status {
        case "可连接", "运行中": return V3Color.successBg
        default: return V3Color.neutralBg
        }
    }

    private var iconForeground: Color {
        if isTesting { return V3Color.info }
        switch server.status {
        case "可连接", "运行中": return V3Color.success
        default: return V3Color.text3
        }
    }

    var body: some View {
        let v = visual
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(iconBackground)
                Image(systemName: "server.rack")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(iconForeground)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 3) {
                Text(server.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Text("\(Store.endpoint(server)) · \(v.detail)")
                    .font(V3Font.num(12, .regular))
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            V3Tag(v.label, tone: v.tone)
            Menu {
                Button("打开终端") { onOpen() }
                Button("测试连接") { onTest() }
                Button("编辑配置") { onEdit() }
                Divider()
                Button("删除服务器", role: .destructive) { onDelete() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(V3Color.text3)
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(V3Color.line, lineWidth: 1)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3SolidCard()
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                    .strokeBorder(V3Color.brand.opacity(0.5), lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onFocus() }
        .onTapGesture(count: 2) { onOpen() }
        .help("点击选中，双击打开终端")
    }
}
