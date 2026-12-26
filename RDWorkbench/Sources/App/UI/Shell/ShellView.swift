// 应用外壳视图：RootView（锁屏 / 主界面二选一）、ShellView（v3 图标工具坞 + 60pt 顶栏 + 内容）、DockButton。
//
// 视觉规范：ui/design/DESIGN-SPEC.md / 子页面-视觉稿.html「Atmosphere v3」——
// 76pt 图标胶囊工具坞（无文字）+ 60pt 玻璃顶栏 + 顶栏搜索/通知/刷新 + 底部头像（工作空间切换入口）。
//
// 分层位置：UI/Shell 是容器层，只负责导航状态、模块裁剪与详情页装配，不承载业务逻辑。
// 维护注意：detailView 的 switch 与 NavItem 一一对应，新增模块要同步改 Navigation.swift；
// 被关掉的模块不能出现在侧栏也不能被通知 / CLI 打开；锁屏判断只在 RootView 做。

import SwiftUI
import Foundation
import AppKit

struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ZStack {
            V3Backdrop()
            if app.lockEnabled && !app.unlocked {
                LockView()
            } else {
                ShellView()
            }
        }
        .frame(minWidth: 1180, minHeight: 760)
        .task { StewardWorkspace.sync(store: app.store) }
        .background(V3Backdrop())
        // 把窗口交给 WindowKeeper：关闭 = 隐藏，Dock 点击可唤回（否则关掉后应用再也打不开）
        .background(WindowAccessor())
    }
}

struct ShellView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var remote: RemoteSession
    @State private var selection: NavItem = ShellView.initialSelection

    /// 图标坞顺序（设计稿 13 页 + 无设计稿的知识库；设置固定在最底部）。
    private let dockOrder: [NavItem] = [
        .dashboard, .hermes, .projects, .tasks, .kb, .ops, .git,
        .mail, .talks, .candidates, .reports, .meetings, .calendar
    ]

    /// 首屏落到哪个模块：自动化测试用 --open-xxx 指定（截图 / UI 验收脚本依赖它），
    /// 没有参数时落首页。--open-assistant 仍映射到 dashboard（旧总管事在首页）。
    private static var initialSelection: NavItem {
        let args = CommandLine.arguments
        if args.contains("--open-hermes") || args.contains("--open-chat") { return .hermes }
        if args.contains("--open-ops") { return .ops }
        if args.contains("--open-candidates") { return .candidates }
        if args.contains("--open-mail") { return .mail }
        if args.contains("--open-projects") { return .projects }
        if args.contains("--open-git") || args.contains("--open-code") { return .git }
        if args.contains("--open-tasks") { return .tasks }
        if args.contains("--open-talks") { return .talks }
        if args.contains("--open-reports") { return .reports }
        if args.contains("--open-meetings") { return .meetings }
        if args.contains("--open-calendar") { return .calendar }
        if args.contains("--open-kb") { return .kb }
        if args.contains("--open-assistant") { return .dashboard }
        if args.contains("--open-ai") { return .ai }
        if args.contains("--open-settings") || args.contains("--open-settings-integrations") { return .settings }
        return .dashboard
    }

    private var visibleItems: [NavItem] {
        NavItem.allCases.filter {
            $0 != .assistant && $0 != .ai && ModulePrefs.isEnabled($0)
        }
    }

    private var dockItems: [NavItem] {
        var items = dockOrder.filter { visibleItems.contains($0) }
        // 兜底：以后新增的模块如果忘了加进 dockOrder，仍出现在设置之前
        for item in visibleItems where item != .settings && !items.contains(item) {
            items.append(item)
        }
        return items
    }

    var body: some View {
        HStack(spacing: 0) {
            dock
            VStack(spacing: 0) {
                V3TitleBar(selection: $selection, items: visibleItems, crumb: selection.title)
                content
            }
        }
        .ignoresSafeArea(edges: .top)
        .onReceive(NotificationCenter.default.publisher(for: .wbOpenAssistant)) { note in
            selection = .assistant
            if let text = note.object as? String, !text.isEmpty {
                app.assistantPrefill = text
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .wbNavigate)) { note in
            // 系统通知点击跳转：object 为 NavItem rawValue（如 "mail" / "tasks" / "calendar"）
            // 被裁掉的模块不跳（否则会打开一个侧栏里不存在的页面）
            if let raw = note.object as? String, let item = NavItem(rawValue: raw), ModulePrefs.isEnabled(item) {
                selection = item
            }
        }
        .onChange(of: app.requestedModule) { _, item in
            guard let item else { return }
            if ModulePrefs.isEnabled(item) { selection = item }
            app.requestedModule = nil
        }
        .onChange(of: app.moduleRevision) { _, _ in
            // 当前所在模块被关掉时，退回首页，避免停在不可达页面
            if !ModulePrefs.isEnabled(selection) { selection = .dashboard }
        }
        .background(V3Backdrop())
        .task { await autoRefreshLoop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // 切回应用时补一次：别让界面停在旧快照上（任务状态改了但页面上没动）
            if let last = remote.lastWorkRefresh, Date().timeIntervalSince(last) < 10 { return }
            Task { _ = await remote.refreshData() }
        }
    }

    /// 在线模式下服务端数据变了（另一台设备 / AI / 插件 / 直接写库），客户端不会自动知道。
    /// 前台每 45 秒拉一次快照 —— 之前只有手动点「刷新数据」才看得到别人的改动。
    private func autoRefreshLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            if Task.isCancelled { break }
            guard remote.isLoggedIn, NSApplication.shared.isActive else { continue }
            if let last = remote.lastWorkRefresh, Date().timeIntervalSince(last) < 20 { continue }
            _ = await remote.refreshData()
        }
    }

    // MARK: - 图标工具坞（76pt）

    private var dock: some View {
        VStack(spacing: 0) {
            // 交通灯占位（隐藏标题栏后红黄绿落在工具坞顶端）——留足高度，别和下面 logo 挤在一起
            Color.clear.frame(height: 54)

            Button {
                selection = .dashboard
            } label: {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(V3Color.brand)
                    .frame(width: 42, height: 42)
                    .overlay {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .shadow(color: V3Color.brand.opacity(0.28), radius: 8, x: 0, y: 6)
            }
            .buttonStyle(.plain)
            .help("RD Workbench · 回到首页")
            .accessibilityLabel("回到首页")
            .padding(.bottom, 16)

            Rectangle()
                .fill(V3Color.line)
                .frame(width: 22, height: 1)
                .padding(.bottom, 16)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    ForEach(dockItems) { item in
                        DockButton(item: item,
                                   selected: selection == item,
                                   badge: badge(for: item),
                                   showLeadingBar: true) {
                            selection = item
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxHeight: .infinity)

            Rectangle()
                .fill(V3Color.line)
                .frame(width: 22, height: 1)
                .padding(.bottom, 12)

            if visibleItems.contains(.settings) {
                DockButton(item: .settings, selected: selection == .settings, badge: 0) {
                    selection = .settings
                }
                .padding(.bottom, 12)
            }

            // 头像 = 工作空间切换（个人 / 单位）：外观与设计稿一致，点击才露出原有切换逻辑
            OrgSwitcher(style: .dockAvatar)
                .padding(.bottom, 6)

            Circle()
                .fill(V3Color.success)
                .frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                .padding(.bottom, 14)
        }
        .frame(width: V3Metric.dockWidth)
        .frame(maxHeight: .infinity)
        .background {
            ZStack {
                VisualEffectView(material: .underWindowBackground, blending: .withinWindow)
                Color.white.opacity(0.42)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(V3Color.line).frame(width: 1)
        }
    }

    private func badge(for item: NavItem) -> Int {
        switch item {
        case .tasks:
            return app.store.tasks.filter { $0.status == "待办" }.count
        case .mail:
            return app.store.mails.filter { $0.folder == "收件箱" && $0.isRead == 0 }.count
        default:
            return 0
        }
    }

    // MARK: - 内容

    private var content: some View {
        ZStack {
            detailView
                .environmentObject(app.store)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder
    var detailView: some View {
        if !ModulePrefs.isEnabled(selection) {
            DashboardView()
        } else {
            switch selection {
            case .dashboard: DashboardView()
            case .hermes: ChatPageView()
            case .assistant: DashboardView()
            case .projects: ProjectsView()
            case .kb: KnowledgeBaseView()
            case .tasks: TasksView()
            case .ops: OpsCenterView()
            case .mail: MailCenterView()
            case .talks: TalksView()
            case .candidates: CandidatesView()
            case .reports: ReportsView()
            case .meetings: MeetingsView()
            case .calendar: CalendarPageView()
            case .git: CodeWorkspaceView()
            case .ai: AIAgentsView()
            case .settings: SettingsView()
            }
        }
    }
}

// MARK: - 顶栏（60pt）

private struct V3TitleBar: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var remote: RemoteSession
    @Binding var selection: NavItem
    let items: [NavItem]
    let crumb: String

    @State private var query = ""
    @State private var refreshing = false
    @State private var refreshError: String?
    @State private var showRefreshError = false
    @State private var showNotifications = false
    @State private var showInbox = false
    @State private var showSearchResults = false
    @State private var unreadNotifications = 0
    @FocusState private var searchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hits: [V3SearchHit] {
        let q = trimmedQuery
        guard !q.isEmpty else { return [] }
        let store = app.store
        var out: [V3SearchHit] = []
        for item in items where item.title.localizedCaseInsensitiveContains(q) || item.hint.localizedCaseInsensitiveContains(q) {
            out.append(V3SearchHit(id: "m-\(item.rawValue)", title: item.title,
                                   subtitle: item.hint, icon: item.dockIcon, module: item))
        }
        for t in store.tasks.filter({ $0.title.localizedCaseInsensitiveContains(q) }).prefix(5) {
            out.append(V3SearchHit(id: "t-\(t.id)", title: t.title,
                                   subtitle: "任务 · \(t.status)", icon: "checkmark.circle", module: .tasks))
        }
        for p in store.projects.filter({ $0.name.localizedCaseInsensitiveContains(q) }).prefix(4) {
            out.append(V3SearchHit(id: "p-\(p.id)", title: p.name,
                                   subtitle: "项目 · \(p.status)", icon: "folder", module: .projects))
        }
        for m in store.mails.filter({ $0.subject.localizedCaseInsensitiveContains(q) }).prefix(5) {
            out.append(V3SearchHit(id: "mail-\(m.id)", title: m.subject,
                                   subtitle: "邮件 · \(m.fromName)", icon: "envelope", module: .mail))
        }
        return Array(out.prefix(20))
    }

    private var refreshHelp: String {
        guard remote.onlineMode, let lastRefresh = remote.lastWorkRefresh else { return "刷新数据" }
        return "最近成功同步：\(lastRefresh.formatted(date: .abbreviated, time: .shortened))"
    }

    var body: some View {
        HStack(spacing: 14) {
            // 品牌 + 面包屑
            HStack(spacing: 10) {
                Text("研发管理平台")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(V3Color.text)
                Text("RD WORKBENCH")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(V3Color.text3)
                Rectangle().fill(V3Color.line).frame(width: 1, height: 16)
                Text(crumb)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // 全局搜索（252×34）
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(V3Color.text3)
                TextField("搜索任务、项目、邮件", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(V3Color.text)
                    .focused($searchFocused)
                    .onSubmit {
                        if let first = hits.first { open(first) }
                    }
                    .onChange(of: query) { _, newValue in
                        showSearchResults = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(V3Color.textFaint)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("⌘K")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(V3Color.text3)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(V3Color.surface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(V3Color.line, lineWidth: 1))
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 252, height: 34)
            .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous).strokeBorder(V3Color.line, lineWidth: 1))
            .overlay(alignment: .topLeading) {
                // ⌘K 聚焦搜索
                Button("") { searchFocused = true }
                    .keyboardShortcut("k", modifiers: .command)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
            .popover(isPresented: $showSearchResults, arrowEdge: .bottom) {
                searchResults
            }
            .help("输入模块名、任务、项目或邮件主题后回车跳转")

            V3IconButton("sparkles", badge: 0) {
                showInbox.toggle()
            }
            .accessibilityLabel("AI 提议")
            .help("AI 提议收件箱")
            .popover(isPresented: $showInbox) {
                AIProposalInboxView()
                    .environmentObject(app)
            }

            V3IconButton("bell", badge: unreadNotifications) {
                showNotifications.toggle()
            }
            .accessibilityLabel("通知中心")
            .help("通知中心")
            .popover(isPresented: $showNotifications) {
                WorkNotificationsView()
                    .environmentObject(app)
            }

            if refreshing {
                ProgressView().controlSize(.small)
                    .frame(width: 34, height: 34)
                    .accessibilityLabel("正在刷新数据")
            } else {
                V3IconButton("arrow.clockwise", badge: refreshError == nil ? 0 : 1) {
                    refreshData()
                }
                .accessibilityLabel("刷新数据")
                .help(refreshError ?? refreshHelp)
                .popover(isPresented: $showRefreshError) {
                    Text(refreshError ?? "")
                        .frame(width: 240, alignment: .leading)
                        .padding(14)
                }
            }
        }
        .padding(.horizontal, 28)
        .frame(height: V3Metric.topbarHeight)
        .background {
            ZStack {
                VisualEffectView(material: .underWindowBackground, blending: .withinWindow)
                Color.white.opacity(0.52)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { searchFocused = false }
        }
        .task(id: showNotifications) {
            guard !showNotifications, remote.onlineMode else { return }
            if let items = try? await remote.workNotifications() {
                unreadNotifications = items.filter { !$0.read }.count
            }
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        let list = hits
        VStack(alignment: .leading, spacing: 2) {
            if list.isEmpty {
                Text("没有匹配结果")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            } else {
                ForEach(list) { hit in
                    Button { open(hit) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: hit.icon)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(V3Color.brand)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(hit.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(V3Color.text)
                                    .lineLimit(1)
                                Text(hit.subtitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(V3Color.text3)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(8)
        .frame(width: 320)
    }

    private func open(_ hit: V3SearchHit) {
        selection = hit.module
        query = ""
        showSearchResults = false
    }

    private func refreshData() {
        refreshError = nil
        guard remote.onlineMode else {
            app.store.reload()
            return
        }
        refreshing = true
        Task {
            refreshError = await remote.refreshData()
            refreshing = false
            showRefreshError = refreshError != nil
        }
    }
}

private struct V3SearchHit: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let module: NavItem
}

// MARK: - 图标坞按钮（42×42 胶囊）

private struct DockButton: View {
    let item: NavItem
    let selected: Bool
    let badge: Int
    var showLeadingBar: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: item.dockIcon)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(selected ? Color.white : (hovering ? V3Color.brand : V3Color.text3))
                .frame(width: 42, height: 42)
                .background {
                    Circle().fill(selected ? V3Color.brand
                                           : (hovering ? V3Color.brand.opacity(0.09) : Color.clear))
                }
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3)
                            .frame(minWidth: 15, minHeight: 15)
                            .background(V3Color.danger, in: Capsule())
                            .offset(x: 1, y: -1)
                    }
                }
                .overlay(alignment: .leading) {
                    if selected && showLeadingBar {
                        Capsule()
                            .fill(V3Color.brand)
                            .frame(width: 3, height: 18)
                            .offset(x: -17)
                    }
                }
                .shadow(color: selected ? V3Color.brand.opacity(0.26) : .clear,
                        radius: 6, x: 0, y: 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(item.title)
        .accessibilityLabel(item.title)
    }
}
