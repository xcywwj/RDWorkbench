import SwiftUI
import AppKit

// AI 助手页（v3「Atmosphere」）。
// 设计真值：ui/design/子页面-视觉稿.html 的 data-page="hermes"（历史 id，内容 = AI 助手 / 服务端会话聊天）。
// 结构：玻璃面板内 236pt 会话侧栏 + 消息区（会话头 / 消息流 / 输入区）。
// 本页设计稿没有顶部状态胶囊条 —— 面板直接顶满 V3Page 的 padding 内容区。
// 页面 class 对应：.ai-body / .sess-side / .sess-top / .sess-search / .sess-list / .sess-item /
// .sess-group / .msg-pane / .msg-head / .msg-scroll / .compress-note / .msg-row / .msg-av /
// .bubble(.user/.ai) / .msg-meta / .card(.card-h/.card-b/.card-f/.kv) / .tool-lines /
// .aiinput(.aiinput-row/.aiinput-box/.aisend/.ai-tools/.chip-btn/.ai-hint)

struct ChatPageView: View {
    @EnvironmentObject var remote: RemoteSession
    @EnvironmentObject var store: Store
    @EnvironmentObject var app: AppState

    @State private var sessions: [RemoteChatSession] = []
    @State private var sessionId: Int64?
    @State private var messages: [ChatMsg] = []
    @State private var input = ""
    @State private var busy = false
    @State private var loaded = false
    @State private var selectedModel = "deepseek-v4-flash"
    /// 知识库范围：0=整个知识库，1=不用知识库（默认），2=指定项目
    @State private var kbScope = 1
    @State private var kbProjectId: Int64 = 0
    @State private var skills: [RemoteSkill] = []
    @State private var showRename = false
    @State private var renameText = ""
    @State private var renaming: RemoteChatSession?
    /// 「交给管家」带入的上下文（邮件 / 任务 / 项目）；带上下文时跨对话保留，切会话即清空
    @State private var contextType: String?
    @State private var contextId: Int64?
    @State private var contextLabel: String?
    /// 会话搜索（设计稿 .sess-search）
    @State private var searchText = ""
    /// 消息列宽：随窗口宽度自适应（窗口越宽列越宽，不留大片空白；上限 1280）
    @State private var columnWidth: CGFloat = 840

    struct ChatMsg: Identifiable {
        var id = UUID()
        let role: String
        var text: String
        var thinking: String = ""
        var tools: [String] = []
        var confirm: ConfirmBox?
        var suggestion: SuggestionBox?
        var time: String = ""
        /// 本轮回复失败 / 出错 → 在最后一条消息下显示「重试」
        var retryable = false

        struct ConfirmBox {
            let id: Int64
            let tool: String
            let args: String
            var result: String
            /// pending / approved / rejected / failed（来自 decide 返回的 status）
            var state: String = "pending"
            /// 执行成功后的回执对象（resultRef == "task" 时 resultId 是任务 id）
            var resultRef: String = ""
            var resultId: Int64 = 0
        }

        struct SuggestionBox {
            let id: Int64
            let text: String
            let action: String
            var status: String   // open / accepted / dismissed
        }
    }

    var body: some View {
        V3Page {
            V3Panel(fill: true) {
                HStack(spacing: 0) {
                    sessionSidebar
                    Rectangle().fill(V3Color.line).frame(width: 1)
                    chatPane
                }
            }
        }
        // 知识库引用链接：workbench://kb/document/<id> → 切到知识库并打开原文
        .environment(\.openURL, OpenURLAction { url in handleDeepLink(url) })
        .task {
            consumeChatContext()
            await loadSessions()
        }
        .onChange(of: app.chatContext) { _, _ in consumeChatContext() }
        .alert("重命名会话", isPresented: $showRename) {
            TextField("标题", text: $renameText)
            Button("保存") {
                guard let target = renaming else { return }
                Task {
                    await remote.renameChatSession(target.id, renameText)
                    sessions = await remote.chatSessions()
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func handleDeepLink(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == "workbench", url.host == "kb" else { return .systemAction }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let id = parts.last.flatMap({ Int64($0) }) else { return .systemAction }
        app.pendingKbDocumentId = id
        app.requestedModule = .kb
        return .handled
    }

    // MARK: - 会话侧栏（.sess-side）

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredSessions: [RemoteChatSession] {
        guard !trimmedSearch.isEmpty else { return sessions }
        return sessions.filter { s in
            let title = s.title.isEmpty ? "未命名" : s.title
            return title.localizedCaseInsensitiveContains(trimmedSearch)
        }
    }

    /// 7 天以内归「最近」，其余归「更早」（设计稿的两个分组）。
    private var recentSessions: [RemoteChatSession] {
        let cutoff = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        return filteredSessions.filter { if let d = parseDate($0.updatedAt) { return d >= cutoff } else { return false } }
    }

    private var earlierSessions: [RemoteChatSession] {
        let cutoff = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        return filteredSessions.filter { if let d = parseDate($0.updatedAt) { return d < cutoff } else { return true } }
    }

    private var sessionSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // .sess-top：标题 + 24×24 新建按钮
            HStack(spacing: 8) {
                Text("AI 助手")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V3Color.text)
                Spacer(minLength: 0)
                Button {
                    Task { await newSession() }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(V3Color.brand)
                        .frame(width: 24, height: 24)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(V3Color.brandSoft))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("新建会话")
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)

            // .sess-search：30pt 搜索框
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(V3Color.text3)
                TextField("搜索会话", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(V3Color.text2)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(V3Color.text3)
                    }
                    .buttonStyle(.plain)
                    .help("清除搜索")
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.85)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(V3Color.line, lineWidth: 1))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            // .sess-list
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if !recentSessions.isEmpty {
                        sessionGroup("最近", recentSessions)
                    }
                    if !earlierSessions.isEmpty {
                        sessionGroup("更早", earlierSessions)
                    }
                    if filteredSessions.isEmpty {
                        Text(trimmedSearch.isEmpty ? "还没有会话" : "没有匹配的会话")
                            .font(.system(size: 11))
                            .foregroundStyle(V3Color.text3)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 2)
                .padding(.bottom, 8)
            }
            .frame(maxHeight: .infinity)

            // 底部 + 新会话
            Button {
                Task { await newSession() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                    Text("新会话").font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(V3Color.brand)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(V3Color.brandSoft))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
        .frame(width: 236)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.white.opacity(0.32))
    }

    @ViewBuilder
    private func sessionGroup(_ title: String, _ items: [RemoteChatSession]) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(V3Color.text3)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 2)
        ForEach(items) { s in
            ChatSessionRow(
                title: s.title.isEmpty ? "未命名" : s.title,
                subtitle: sessionSubtitle(s.updatedAt),
                active: s.id == sessionId,
                open: { Task { await open(s.id) } },
                rename: {
                    renaming = s
                    renameText = s.title
                    showRename = true
                },
                delete: {
                    Task {
                        await remote.deleteChatSession(s.id)
                        if sessionId == s.id { sessionId = nil; messages = [] }
                        sessions = await remote.chatSessions()
                    }
                }
            )
        }
    }

    // MARK: - 消息区（.msg-pane）

    /// 服务端已压缩过更早对话时，在会话顶部给一条可见提示，避免用户以为「它忘了」
    private var compacted: Bool {
        guard let sid = sessionId else { return false }
        return sessions.first(where: { $0.id == sid })?.compacted == true
    }

    private var chatPane: some View {
        VStack(spacing: 0) {
            chatHead
            Rectangle().fill(V3Color.line).frame(height: 1)
            messageStream
            Rectangle().fill(V3Color.line).frame(height: 1)
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.42))
    }

    private var chatHead: some View {
        HStack(spacing: 10) {
            Text(currentTitle)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(V3Color.text)
                .lineLimit(1)
            if !messages.isEmpty {
                Text("\(messages.count) 条消息")
                    .font(.system(size: 10.5))
                    .foregroundStyle(V3Color.text3)
            }
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                Circle()
                    .fill(remote.isLoggedIn ? V3Color.success : V3Color.warning)
                    .frame(width: 6, height: 6)
                Text(remote.isLoggedIn ? "服务端在线" : "未登录")
                    .font(.system(size: 10.5))
                    .foregroundStyle(remote.isLoggedIn ? V3Color.success : V3Color.warning)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var messageStream: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 11) {
                    if compacted {
                        Text("更早的对话已压缩为摘要，目标、结论与待办仍会带进后续回答")
                            .font(.system(size: 10))
                            .foregroundStyle(V3Color.text3)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity)
                            .background(RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous)
                                .fill(V3Color.line.opacity(0.4)))
                    }
                    if messages.isEmpty {
                        emptyState
                    }
                    ForEach(messages) { msg in
                        messageRow(msg)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: messages.count) { _, _ in
                scrollToBottom(proxy, animated: true)
            }
            .onChange(of: messages.last?.id) { _, _ in
                scrollToBottom(proxy, animated: false)
            }
            .onChange(of: messages.last?.text.count ?? 0) { _, _ in
                scrollToBottom(proxy, animated: false)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            let target = max(520, min(w - 48, 1280))
            if abs(target - columnWidth) > 0.5 { columnWidth = target }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let last = messages.last else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
        } else {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(V3Color.brand.opacity(0.6))
            Text("问点什么")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(V3Color.text)
            Text("项目、任务、知识库都能查；建任务、改状态会让你确认。")
                .font(.system(size: 12))
                .foregroundStyle(V3Color.text3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 70)
    }

    // MARK: - 消息行（.msg-row）

    @ViewBuilder
    private func messageRow(_ msg: ChatMsg) -> some View {
        if msg.role == "user" {
            HStack(alignment: .top, spacing: 10) {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(msg.text)
                        .font(.system(size: 13.5))
                        .lineSpacing(4)
                        .foregroundStyle(V3Color.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(
                            UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                                   bottomTrailingRadius: 5, topTrailingRadius: 16,
                                                   style: .continuous)
                                .fill(V3Color.brand.opacity(0.10))
                        )
                        .frame(maxWidth: columnWidth - 44, alignment: .trailing)
                    if !msg.time.isEmpty {
                        Text(msg.time)
                            .font(.system(size: 10))
                            .foregroundStyle(V3Color.text3)
                            .padding(.top, 4)
                    }
                }
                ChatAvatar(text: meAvatarText, isAI: false)
            }
            .frame(maxWidth: columnWidth, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .center)
        } else if msg.role == "system" {
            Text(msg.text)
                .font(.system(size: 11.5))
                .foregroundStyle(V3Color.text3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: columnWidth - 44, alignment: .center)
                .frame(maxWidth: columnWidth, alignment: .center)
                .frame(maxWidth: .infinity, alignment: .center)
        } else {
            HStack(alignment: .top, spacing: 10) {
                ChatAvatar(text: "AI", isAI: true)
                VStack(alignment: .leading, spacing: 0) {
                    if !msg.thinking.isEmpty { thinkingBlock(msg.thinking) }
                    if !msg.tools.isEmpty { toolLines(msg.tools) }
                    if !msg.text.isEmpty { aiBubble(msg.text) }
                    if let c = msg.confirm { confirmCard(c) }
                    if let s = msg.suggestion { suggestionCard(s, msgId: msg.id) }
                    if msg.retryable, msg.id == messages.last?.id {
                        retryButton(msg)
                    }
                    if !msg.time.isEmpty {
                        Text(msg.time)
                            .font(.system(size: 10))
                            .foregroundStyle(V3Color.text3)
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: columnWidth - 44, alignment: .leading)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: columnWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var meAvatarText: String {
        if let u = remote.user {
            let name = (u.nickname?.isEmpty == false ? u.nickname! : u.username)
            if let c = name.first { return String(c).uppercased() }
        }
        return "我"
    }

    /// AI 白气泡：Markdown 正文（.bubble.ai：白底 / 1px line / 左下 5pt 圆角 / 轻影）
    private func aiBubble(_ text: String) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 5,
                                           bottomTrailingRadius: 16, topTrailingRadius: 16,
                                           style: .continuous)
        return MarkdownView(text: text, size: 13.5)
            .foregroundStyle(V3Color.text2)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .frame(maxWidth: columnWidth - 44, alignment: .leading)
            .background(shape.fill(V3Color.surface))
            .overlay(shape.strokeBorder(V3Color.line, lineWidth: 1))
            .shadow(color: V3Color.shadowTask, radius: 4, x: 0, y: 2)
    }

    private func thinkingBlock(_ text: String) -> some View {
        DisclosureGroup {
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(V3Color.text3)
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        } label: {
            Text("思考过程")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(V3Color.text3)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
            .fill(V3Color.neutralBg.opacity(0.5)))
        .padding(.bottom, 7)
    }

    /// .tool-lines：工具进度（等宽 10pt，✓ 成功 / ✕ 失败）
    private func toolLines(_ tools: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(tools, id: \.self) { raw in
                let parts = raw.components(separatedBy: " · ")
                let name = parts.first ?? raw
                let hasStatus = parts.count > 1
                let ok = !hasStatus || parts.last == "成功"
                HStack(spacing: 5) {
                    Text(ok ? "✓" : "✕")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(ok ? V3Color.success : V3Color.danger)
                    Text(toolDisplayName(name))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(V3Color.text3)
                    if hasStatus && !ok {
                        Text("失败")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(V3Color.danger)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
        .overlay(alignment: .top) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
        .padding(.top, 7)
    }

    // MARK: - 确认卡（.card / .card-h / .card-b / .card-f / .kv）

    private func confirmCard(_ c: ChatMsg.ConfirmBox) -> some View {
        let decided = c.state != "pending" || !c.result.isEmpty
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(V3Color.warning)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(V3Color.warningBg))
                Text("需要确认 · \(toolDisplayName(c.tool))")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                confirmStatusTag(c.state)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .overlay(alignment: .bottom) { Rectangle().fill(V3Color.line).frame(height: 1) }

            confirmArgs(c.args)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !decided {
                HStack(spacing: 8) {
                    confirmButton("执行", primary: true) { decide(c, approve: true) }
                    confirmButton("取消", primary: false) { decide(c, approve: false) }
                    Spacer(minLength: 8)
                    Text("不点「执行」就不会执行")
                        .font(.system(size: 10))
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.5))
                .overlay(alignment: .top) { Rectangle().fill(V3Color.line).frame(height: 1) }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(c.result.isEmpty ? "已处理" : c.result)
                        .font(.system(size: 11.5))
                        .foregroundStyle(V3Color.text2)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                    if c.resultRef == "task", c.resultId > 0 {
                        Button {
                            app.pendingOpenTaskId = c.resultId
                            app.requestedModule = .tasks
                        } label: {
                            Label("打开任务", systemImage: "arrow.up.right.square")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(V3Color.brand)
                    }
                    if c.state == "failed" {
                        HStack(spacing: 8) {
                            confirmButton("重试", primary: true) { decide(c, approve: true) }
                            Text("上次执行失败，未写入；可重试")
                                .font(.system(size: 10))
                                .foregroundStyle(V3Color.text3)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.5))
                .overlay(alignment: .top) { Rectangle().fill(V3Color.line).frame(height: 1) }
            }
        }
        .frame(maxWidth: columnWidth - 44, alignment: .leading)
        .background(V3Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(V3Color.line, lineWidth: 1))
        .shadow(color: V3Color.shadowTask, radius: 4, x: 0, y: 2)
        .padding(.top, 8)
    }

    private func confirmStatusTag(_ state: String) -> V3Tag {
        switch state {
        case "approved": return V3Tag("已执行", tone: .done)
        case "rejected": return V3Tag("已取消", tone: .neutral)
        case "failed": return V3Tag("执行失败", tone: .high)
        default: return V3Tag("待确认", tone: .todo)
        }
    }

    private func confirmButton(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: primary ? .semibold : .medium))
                .foregroundStyle(primary ? Color.white : V3Color.text2)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(primary ? V3Color.brand : Color.white)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(primary ? Color.clear : V3Color.line, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 参数区：JSON 参数 → .kv 两列网格（64pt 标签列）；非 JSON 则原文展示。
    @ViewBuilder
    private func confirmArgs(_ args: String) -> some View {
        let rows = parseArgRows(args)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: 10) {
                        Text(row.label)
                            .font(.system(size: 12))
                            .foregroundStyle(V3Color.text3)
                            .frame(width: 64, alignment: .leading)
                        Text(row.value)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(V3Color.text2)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } else {
            let trimmed = args.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                Text(trimmed)
                    .font(.system(size: 12))
                    .foregroundStyle(V3Color.text2)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous)
                        .fill(Color.white.opacity(0.7)))
            }
        }
    }

    private struct ArgRow: Identifiable {
        let id: String
        let label: String
        let value: String
    }

    private func parseArgRows(_ args: String) -> [ArgRow] {
        guard let data = args.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any], !dict.isEmpty else { return [] }
        let order = ["title", "name", "priority", "projectId", "taskId", "status",
                     "dueDate", "assignee", "detail", "content", "mailIds",
                     "slug", "summary", "steps", "kind", "id"]
        let keys = dict.keys.sorted { a, b in
            let ia = order.firstIndex(of: a) ?? order.count
            let ib = order.firstIndex(of: b) ?? order.count
            if ia != ib { return ia < ib }
            return a < b
        }
        return keys.map { key in
            ArgRow(id: key, label: argLabel(key), value: argValue(key: key, any: dict[key]!))
        }
    }

    private func argLabel(_ key: String) -> String {
        switch key {
        case "title": return "任务标题"
        case "name": return "名称"
        case "priority": return "优先级"
        case "projectId": return "项目"
        case "taskId": return "任务"
        case "status": return "状态"
        case "dueDate": return "截止日期"
        case "assignee": return "执行人"
        case "detail": return "详情"
        case "content": return "内容"
        case "mailIds": return "邮件"
        case "slug": return "标识"
        case "summary": return "简介"
        case "steps": return "步骤"
        case "kind": return "类型"
        case "id": return "ID"
        default: return key
        }
    }

    private func argValue(key: String, any: Any) -> String {
        if any is NSNull { return "—" }
        if let n = any as? NSNumber {
            if key == "projectId" {
                if let p = store.projects.first(where: { $0.id == n.int64Value }) { return p.name }
            }
            if key == "taskId" {
                if let t = store.tasks.first(where: { $0.id == n.int64Value }) { return t.title }
            }
            return n.stringValue
        }
        if let s = any as? String { return s.isEmpty ? "—" : s }
        if let arr = any as? [Any] { return arr.map { argValue(key: key, any: $0) }.joined(separator: "、") }
        if let d = any as? [String: Any] {
            if JSONSerialization.isValidJSONObject(d),
               let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]),
               let s = String(data: data, encoding: .utf8) { return s }
            return "\(d)"
        }
        return "\(any)"
    }

    // MARK: - 管家建议卡

    private func suggestionCard(_ s: ChatMsg.SuggestionBox, msgId: UUID) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "lightbulb")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(V3Color.brand)
                Text("管家建议")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(V3Color.brand)
                Spacer(minLength: 8)
                suggestionStatusTag(s.status)
            }
            Text(s.text)
                .font(.system(size: 13))
                .lineSpacing(4)
                .foregroundStyle(V3Color.text2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous)
                    .fill(Color.white.opacity(0.8)))
            if !s.action.isEmpty {
                Text("建议下一步：\(s.action)")
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundStyle(V3Color.text2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if s.status == "open" {
                HStack(spacing: 8) {
                    confirmButton("采纳", primary: true) {
                        decideSuggestion(s, msgId: msgId, accept: true)
                    }
                    confirmButton("忽略", primary: false) {
                        decideSuggestion(s, msgId: msgId, accept: false)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: columnWidth - 44, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
            .fill(V3Color.brand.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
            .strokeBorder(V3Color.brand.opacity(0.22), lineWidth: 1))
        .padding(.top, 8)
    }

    private func suggestionStatusTag(_ status: String) -> V3Tag {
        switch status {
        case "accepted": return V3Tag("已采纳", tone: .done)
        case "dismissed": return V3Tag("已忽略", tone: .neutral)
        default: return V3Tag("待处理", tone: .todo)
        }
    }

    // MARK: - 错误重试

    private func retryButton(_ msg: ChatMsg) -> some View {
        Button {
            retry(msg)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                Text("重试").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(V3Color.brand)
            .padding(.horizontal, 9)
            .frame(height: 25)
            .background(Capsule().fill(V3Color.brandSoft))
            .overlay(Capsule().strokeBorder(V3Color.brandLine, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .padding(.top, 7)
    }

    /// 重发上一条用户消息：移除失败回复与原用户气泡，再走同一套 send() 流程。
    private func retry(_ msg: ChatMsg) {
        guard !busy, let idx = messages.firstIndex(where: { $0.id == msg.id }) else { return }
        guard let userMsg = messages[..<idx].last(where: { $0.role == "user" }) else { return }
        let text = userMsg.text
        messages.removeSubrange(idx...)
        if let uidx = messages.firstIndex(where: { $0.id == userMsg.id }) {
            messages.remove(at: uidx)
        }
        input = text
        send()
    }

    // MARK: - 输入区（.aiinput）

    private var composer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label = contextLabel, !label.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "scope").font(.system(size: 10, weight: .medium))
                    Text("当前上下文：\(label)")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        clearChatContext()
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .help("移除上下文")
                }
                .foregroundStyle(V3Color.brand)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .fill(V3Color.brandSoft))
                .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .strokeBorder(V3Color.brandLine, lineWidth: 1))
                .padding(.bottom, 8)
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("问点什么…", text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(V3Color.text2)
                    .lineSpacing(3)
                    .lineLimit(1...4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: 42, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .fill(Color.white.opacity(0.9)))
                    .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .strokeBorder(V3Color.line, lineWidth: 1))
                    .onSubmit { send() }

                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(sendEnabled ? V3Color.brand : V3Color.text3.opacity(0.35)))
                        .shadow(color: sendEnabled ? V3Color.brand.opacity(0.26) : .clear,
                                radius: 5, x: 0, y: 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!sendEnabled)
                .keyboardShortcut(.return, modifiers: [])
                .help("发送")
            }

            HStack(spacing: 7) {
                ChatChipButton(title: "附件") { pickAttachment() }
                Menu {
                    if skills.isEmpty {
                        Text("暂无技能（可在技能库新建）")
                    } else {
                        ForEach(skills.prefix(20)) { skill in
                            Button(skill.name ?? skill.slug ?? "技能") { insertSkill(skill) }
                        }
                    }
                } label: {
                    ChatChipLabel(title: "技能")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Menu {
                    Button("deepseek-v4-flash（默认）") { selectedModel = "deepseek-v4-flash" }
                    Button("deepseek-v4-pro（更强）") { selectedModel = "deepseek-v4-pro" }
                } label: {
                    ChatChipLabel(title: selectedModel, active: true)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Menu {
                    Button("整个知识库") { kbScope = 0 }
                    Button("不用知识库") { kbScope = 1 }
                    Divider()
                    ForEach(store.projects) { p in
                        Button("仅：\(p.name)") { kbScope = 2; kbProjectId = p.id }
                    }
                } label: {
                    ChatChipLabel(title: kbChipTitle, active: kbScope != 1)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Spacer(minLength: 4)
                Text("Enter 发送 · Shift+Enter 换行")
                    .font(.system(size: 10))
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 16)
        .padding(.top, 11)
        .padding(.bottom, 10)
        .background(V3Color.surface)
    }

    private var kbChipTitle: String {
        if kbScope == 0 { return "整个知识库" }
        if kbScope == 1 { return "不用知识库" }
        if let p = store.projects.first(where: { $0.id == kbProjectId }) { return "仅：\(p.name)" }
        return "仅项目"
    }

    private var sendEnabled: Bool {
        !busy && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && remote.isLoggedIn
    }

    private var currentTitle: String {
        if let s = sessions.first(where: { $0.id == sessionId }) { return s.title.isEmpty ? "新会话" : s.title }
        return "新会话"
    }

    private func toolDisplayName(_ tool: String) -> String {
        switch tool {
        case "create_task": return "创建任务"
        case "update_task": return "更新任务"
        case "create_skill": return "创建技能"
        case "mark_mails_read": return "标记邮件已读"
        case "remember": return "记入长期记忆"
        case "list_projects": return "列出项目"
        case "list_tasks": return "读取任务"
        case "search_knowledge": return "检索知识库"
        case "list_mails": return "查看邮件"
        case "find_skills": return "查询技能"
        case "load_skill": return "读取技能"
        case "recall": return "查询长期记忆"
        case "suggest_next": return "给出建议"
        default: return tool
        }
    }

    // MARK: - 数据

    private func loadSessions() async {
        guard remote.isLoggedIn else { loaded = true; return }
        sessions = (try? await remote.chatSessions()) ?? []
        skills = (try? await remote.skills()) ?? []
        if contextType == nil, let first = sessions.first, sessionId == nil {
            await open(first.id)
        }
        loaded = true
    }

    private func open(_ id: Int64) async {
        clearChatContext()
        sessionId = id
        let rows = (try? await remote.chatMessages(sessionId: id)) ?? []
        messages = rows.map { row in
            var msg = ChatMsg(role: row.role, text: row.content, time: shortTime(row.createdAt))
            // 未决确认跟着历史一起恢复，重开会话也能直接点「执行 / 取消」
            if let cid = row.confirmId, let tool = row.confirmTool {
                msg.confirm = ChatMsg.ConfirmBox(id: cid, tool: tool, args: row.confirmArgs ?? "", result: "")
            }
            return msg
        }
    }

    private func newSession() async {
        clearChatContext()
        sessionId = nil
        messages = []
    }

    /// 消费 AppState 里由邮件 / 任务 / 通知页写入的「交给管家」请求：新开对话并预填输入框。
    private func consumeChatContext() {
        guard let ctx = app.chatContext else { return }
        app.chatContext = nil
        contextType = ctx.type.isEmpty ? nil : ctx.type
        contextId = ctx.type.isEmpty ? nil : ctx.id
        contextLabel = ctx.label.isEmpty ? nil : ctx.label
        sessionId = nil
        messages = []
        input = ctx.prefill
    }

    private func clearChatContext() {
        contextType = nil
        contextId = nil
        contextLabel = nil
    }

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        // 未登录时以前是静默 return，用户点发送毫无反应、也看不到原因；
        // 这里显式提示，避免把「掉登录」误判成「AI 坏了」。
        guard remote.isLoggedIn else {
            messages.append(ChatMsg(role: "system",
                                    text: "尚未登录服务端，无法对话。请到「设置 → 服务端连接」用账号密码登录后重试。",
                                    time: nowText()))
            return
        }
        input = ""
        messages.append(ChatMsg(role: "user", text: text, time: nowText()))
        let reply = ChatMsg(role: "assistant", text: "", time: nowText())
        messages.append(reply)
        busy = true
        let replyId = reply.id

        Task {
            do {
                for try await event in remote.agentStream(
                    message: text, sessionId: sessionId, model: selectedModel,
                    useKnowledge: kbScope != 1,
                    kbProjectId: kbScope == 2 ? kbProjectId : nil,
                    contextType: contextType, contextId: contextId) {
                    switch event.name {
                    case "session":
                        if let sid = (event.payload["id"] as? NSNumber)?.int64Value {
                            sessionId = sid
                        }
                    case "thinking":
                        append(event.payload["text"] as? String ?? "", to: replyId, keyPath: \.thinking)
                    case "delta":
                        append(event.payload["text"] as? String ?? "", to: replyId, keyPath: \.text)
                    case "tool":
                        let name = event.payload["name"] as? String ?? ""
                        let ok = (event.payload["ok"] as? Bool) ?? false
                        if let idx = messages.firstIndex(where: { $0.id == replyId }) {
                            messages[idx].tools.append("\(name) · \(ok ? "成功" : "失败")")
                        }
                    case "confirm.required":
                        if let idx = messages.firstIndex(where: { $0.id == replyId }) {
                            messages[idx].confirm = ChatMsg.ConfirmBox(
                                id: (event.payload["id"] as? NSNumber)?.int64Value ?? 0,
                                tool: event.payload["tool"] as? String ?? "",
                                args: event.payload["arguments"] as? String ?? "",
                                result: "")
                        }
                    case "suggestion":
                        let sid = (event.payload["id"] as? NSNumber)?.int64Value ?? 0
                        let suggestionText = event.payload["text"] as? String ?? ""
                        if sid > 0, !suggestionText.isEmpty,
                           let idx = messages.firstIndex(where: { $0.id == replyId }) {
                            messages[idx].suggestion = ChatMsg.SuggestionBox(
                                id: sid,
                                text: suggestionText,
                                action: event.payload["action"] as? String ?? "",
                                status: "open")
                        }
                    case "error":
                        if let idx = messages.firstIndex(where: { $0.id == replyId }) {
                            messages[idx].text = "出错了：\(event.payload["message"] as? String ?? "未知错误")"
                            messages[idx].retryable = true
                        }
                    default:
                        break
                    }
                }
            } catch {
                if let idx = messages.firstIndex(where: { $0.id == replyId }) {
                    messages[idx].text = "失败：\(error.localizedDescription)"
                    messages[idx].retryable = true
                }
            }
            busy = false
            sessions = (try? await remote.chatSessions()) ?? sessions
        }
    }

    private func decide(_ c: ChatMsg.ConfirmBox, approve: Bool) {
        Task {
            do {
                let result = try await remote.decide(id: c.id, approve: approve)
                if let idx = messages.firstIndex(where: { row in
                    row.confirm?.id == c.id
                }) {
                    messages[idx].confirm?.result = result.result
                    messages[idx].confirm?.state = result.status
                    messages[idx].confirm?.resultRef = result.resultRef ?? ""
                    messages[idx].confirm?.resultId = result.resultId ?? 0
                }
                messages.append(ChatMsg(role: "system", text: result.result))
                // 写操作执行完立刻拉一次快照，否则看板/列表还停在旧状态
                await RemoteBridge.shared.refresh?()
            } catch {
                messages.append(ChatMsg(role: "system", text: "操作失败：\(error.localizedDescription)"))
            }
        }
    }

    private func decideSuggestion(_ s: ChatMsg.SuggestionBox, msgId: UUID, accept: Bool) {
        Task {
            do {
                try await remote.decideSuggestion(id: s.id, accept: accept)
                if let idx = messages.firstIndex(where: { $0.id == msgId }),
                   messages[idx].suggestion?.id == s.id {
                    messages[idx].suggestion?.status = accept ? "accepted" : "dismissed"
                }
            } catch {
                messages.append(ChatMsg(role: "system", text: "建议处理失败：\(error.localizedDescription)"))
            }
        }
    }

    private func append(_ text: String, to id: UUID, keyPath: WritableKeyPath<ChatMsg, String>) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[idx][keyPath: keyPath] += text
    }

    // MARK: - 附件 / 技能

    private func pickAttachment() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ext = url.pathExtension.lowercased()
        let textExts = ["txt", "md", "json", "log", "csv", "swift", "java", "py", "js", "ts", "yml", "yaml", "xml", "html", "sql"]
        if !textExts.contains(ext) {
            messages.append(ChatMsg(role: "system", text: "暂只支持文本类附件（txt/md/json/log/csv/代码等），已选择 \(url.lastPathComponent)"))
            return
        }
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            messages.append(ChatMsg(role: "system", text: "读取附件失败：\(url.lastPathComponent)"))
            return
        }
        let clipped = String(content.prefix(20_000))
        input = "【附件：\(url.lastPathComponent)】\n" + clipped + "\n\n" + input
    }

    private func insertSkill(_ skill: RemoteSkill) {
        let name = skill.name ?? skill.slug ?? "技能"
        let steps = skill.steps ?? ""
        input = "【使用技能：\(name)】\n\(steps)\n\n" + input
    }

    // MARK: - 工具

    /// 复用 formatter：流式回复期间 body 每次刷新都会重算侧栏时间，不能每次新建 formatter。
    private static let isoPlain: ISO8601DateFormatter = ISO8601DateFormatter()
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let fmtHM: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let fmtMD: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f
    }()
    private static let fmtMDHM: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    private func parseDate(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        if let d = Self.isoPlain.date(from: iso) { return d }
        return Self.isoFrac.date(from: iso)
    }

    private func isToday(_ iso: String?) -> Bool {
        guard let date = parseDate(iso) else { return false }
        return Calendar.current.isDateInToday(date)
    }

    /// 会话行副标题：今天 → 「2 小时前」；昨天 → 「昨天 18:42」；更早 → 「12-15」
    private func sessionSubtitle(_ iso: String?) -> String {
        guard let date = parseDate(iso) else { return "—" }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            let mins = Int(Date().timeIntervalSince(date) / 60)
            if mins < 1 { return "刚刚" }
            if mins < 60 { return "\(mins) 分钟前" }
            return "\(mins / 60) 小时前"
        }
        if cal.isDateInYesterday(date) {
            return "昨天 " + Self.fmtHM.string(from: date)
        }
        return Self.fmtMD.string(from: date)
    }

    private func shortTime(_ iso: String?) -> String {
        guard let date = parseDate(iso) else { return "" }
        return Calendar.current.isDateInToday(date)
            ? Self.fmtHM.string(from: date)
            : Self.fmtMDHM.string(from: date)
    }

    private func nowText() -> String {
        Self.fmtHM.string(from: Date())
    }
}

// MARK: - 消息头像（.msg-av）

private struct ChatAvatar: View {
    let text: String
    let isAI: Bool

    var body: some View {
        ZStack {
            if isAI {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [V3Color.brandAccent, V3Color.brand],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(V3Color.text2)
            }
            Text(text)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: 28, height: 28)
    }
}

// MARK: - 会话行（.sess-item）

private struct ChatSessionRow: View {
    let title: String
    let subtitle: String
    let active: Bool
    let open: () -> Void
    let rename: () -> Void
    let delete: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? V3Color.brand : V3Color.text)
                    .lineLimit(1)
                    .padding(.leading, 6)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
                    .padding(.leading, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .fill(active ? V3Color.surface : (hovering ? Color.white.opacity(0.7) : Color.clear))
                    .shadow(color: active ? V3Color.shadowTask : .clear, radius: 4, x: 0, y: 2)
            )
            .overlay(alignment: .leading) {
                if active {
                    Capsule()
                        .fill(V3Color.brand)
                        .frame(width: 3)
                        .padding(.vertical, 9)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("重命名") { rename() }
            Button("删除", role: .destructive) { delete() }
        }
    }
}

// MARK: - 输入区 chip（.chip-btn）

private struct ChatChipButton: View {
    let title: String
    var active: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .lineLimit(1)
                .foregroundStyle(active || hovering ? V3Color.brand : V3Color.text2)
                .padding(.horizontal, 9)
                .frame(height: 25)
                .background(Capsule().fill(active ? V3Color.brand.opacity(0.09) : Color.white.opacity(0.8)))
                .overlay(Capsule().strokeBorder(active ? V3Color.brand.opacity(0.3) : (hovering ? V3Color.brand : V3Color.line),
                                                lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct ChatChipLabel: View {
    let title: String
    var active: Bool = false

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: active ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle(active ? V3Color.brand : V3Color.text2)
            .padding(.horizontal, 9)
            .frame(height: 25)
            .background(Capsule().fill(active ? V3Color.brand.opacity(0.09) : Color.white.opacity(0.8)))
            .overlay(Capsule().strokeBorder(active ? V3Color.brand.opacity(0.3) : V3Color.line, lineWidth: 1))
            .contentShape(Capsule())
    }
}
