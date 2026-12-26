// 总管事的主对话页：多轮对话 + 流式渲染 + 动作确认卡，首页内嵌卡片与独立页面共用。
//
// 分层：UI/Features/Chief 的装配层。消息行 / 侧栏 / 输入卡 / 弹层拆在同目录独立文件，
// 这里只留状态、Agent 循环（工具闭环 + 文本动作块两条路径）、会话持久化与键盘监听。
// 维护注意：send() 最多 3 轮「模型 → 自动技能 → 回喂」；流式过程中要一直把未闭合的动作块藏住；
// 历史会话兼容两种 actionsJSON 格式，改持久化结构时要同时兼容老数据。

import SwiftUI

struct ChiefAgentView: View {
    /// true = 首页内嵌卡片形态（无页头，标题区在卡片里）；false = 独立页面
    var compact: Bool = false

    @EnvironmentObject var store: Store
    @EnvironmentObject var app: AppState

    @State private var msgs: [ChiefMsg] = []
    @State private var input = ""
    @State private var running = false
    @State private var expandedThinking: Set<UUID> = []   // 哪些消息的思考过程被展开
    @State private var statusLine = ""
    @State private var actionStates: [UUID: String] = [:]   // 动作 ID → 执行回执
    @State private var chatTask: Task<Void, Never>?
    @State private var scrollTarget: UUID?
    @State private var showMailAgents = false
    /// 是否贴着底部（用户手动上滑看历史时为 false，此时暂停自动跟随）
    @State private var atBottom = true
    @FocusState private var inputFocused: Bool
    @State private var keyMonitor: Any?
    // 会话列表
    @State private var showSessions = true
    @State private var searchText = ""
    @State private var showCommandPicker = false
    @State private var renaming: ChatSession?
    @State private var renameText = ""
    // 空态模式切换：对话 / 工作
    @State private var chatMode = "对话"
    /// 输入大卡片底色（设计稿 #F4F5F7）
    private let inputCardBg = Color(red: 0.957, green: 0.961, blue: 0.969)

    /// 「对话」模式推荐
    private let casualPrompts: [(String, String, String)] = [
        ("整理今天的工作", "sparkles", "帮我整理今天的工作：有哪些待办、今天该做什么、哪些事需要跟进？"),
        ("看看有没有新邮件", "envelope.badge", "帮我看看最近有没有重要的新邮件"),
        ("写一封邮件", "envelope", "帮我写一封邮件草稿，收件人和要点我来说："),
        ("随便聊聊", "bubble.left", "我们随便聊聊，我一边干活一边陪你。"),
    ]
    /// 「工作」模式推荐
    private let workPrompts: [(String, String, String)] = [
        ("新建一个任务", "checklist", "帮我创建一个任务，标题、负责人和工期我来补充："),
        ("生成今日研发日报", "doc.text", "帮我生成今日研发日报：汇总关联仓库提交与任务进展"),
        ("整理会议纪要", "note.text", "帮我整理一段会议纪要，要点和行动项我来口述："),
    ]
    /// 当前模式下的推荐项
    private var activePrompts: [(String, String, String)] { chatMode == "对话" ? casualPrompts : workPrompts }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !running
    }

    /// 头部副标题：空态用固定介绍，会话中显示会话名与恢复状态
    private var subtitle: String {
        if running { return "正在思考…" }
        if msgs.isEmpty { return "工作助手 · 记住任务 · 运维助手 · 一句话直达" }
        let title = store.chatSessions.first(where: { $0.id == store.activeChatId })?.title ?? "会话"
        return "\(title) · 上下文已恢复 · \(msgs.count) 条消息"
    }

    /// 首页内嵌的会话子栏旁边板上仍保留搜索框
    private var agent: AgentItem? { store.agent(slug: "chief-steward") }

    var body: some View {
        HStack(spacing: 0) {
            if showSessions { sessionSidebar }
            VStack(spacing: 0) {
                if compact { compactHeader } else { header }
                Divider().overlay(DSColor.divider)

                if msgs.isEmpty {
                    welcome
                } else {
                    chatList
                }

                inputCard
            }
        }
        .background(compact ? DSColor.surface : DSColor.bg)
        .clipShape(RoundedRectangle(cornerRadius: compact ? 14 : 0, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 14 : 0, style: .continuous)
                .stroke(compact ? DSColor.borderSoft : Color.clear, lineWidth: 1)
        )
        .sheet(isPresented: $showMailAgents) {
            ChiefMailAgentsSheet().environmentObject(store)
        }
        .alert("重命名会话", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } })) {
            TextField("会话名称", text: $renameText)
            Button("确定") {
                if let s = renaming {
                    let t = renameText.trimmingCharacters(in: .whitespaces)
                    store.renameChatSession(s.id, title: t.isEmpty ? s.title : t)
                }
                renaming = nil
            }
            Button("取消", role: .cancel) { renaming = nil }
        } message: {
            Text("改名只影响列表显示，不影响会话内容")
        }
        .onAppear {
            restoreChat()
            consumePrefill()
            installSendShortcut()
        }
        .onDisappear { removeSendShortcut() }
        .onChange(of: app.assistantPrefill) { _ in consumePrefill() }
        // 切工作空间：清掉上一空间的对话，恢复新空间自己的会话（各聊各的）
        .onReceive(NotificationCenter.default.publisher(for: .wbOrgChanged)) { _ in
            if running { chatTask?.cancel(); running = false }
            msgs = []
            actionStates = [:]
            expandedThinking = []
            statusLine = ""
            atBottom = true
            restoreChat()
        }
    }

    /// 首页内嵌卡片的标题条
    private var compactHeader: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { showSessions.toggle() }
            } label: {
                Image(systemName: showSessions ? "sidebar.left" : "sidebar.leading")
                    .font(.system(size: 12))
                    .foregroundStyle(DSColor.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(DSColor.surfaceAlt))
            }
            .buttonStyle(.plain)
            .help(showSessions ? "收起会话列表" : "展开会话列表")
            DSIconTile(systemName: "wand.and.stars", size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("总管事 · AI 助手")
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DSColor.text)
                // 设计稿：会话中显示「会话名 · 上下文已恢复 · N 条消息」
                Text(subtitle)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Circle().fill(DSColor.success).frame(width: 6, height: 6)
            Button {
                if let s = store.chatSessions.first(where: { $0.id == store.activeChatId }) {
                    deleteSession(s)
                }
            } label: {
                Image(systemName: "trash").font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DSColor.textTertiary)
            .help("删除当前会话")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    // MARK: 页头

    private var header: some View {
        HStack(alignment: .top) {
            DSPageHeader(subtitle: running ? "正在思考…" : "首页 AI 助手 · 可直接操作工作台数据")
            Spacer()
            HStack(spacing: 8) {
                Button {
                    showMailAgents = true
                } label: {
                    Label("邮件 Agent", systemImage: "envelope.badge")
                }
                .buttonStyle(.dsSecondary)
                if !msgs.isEmpty {
                    Button {
                        if let s = store.chatSessions.first(where: { $0.id == store.activeChatId }) {
                            deleteSession(s)
                        }
                    } label: {
                        Label("删除当前会话", systemImage: "trash")
                    }
                    .buttonStyle(.dsSecondary)
                }
            }
        }
        .padding(.horizontal, DSSpacing.pagePadding)
        .padding(.vertical, 12)
    }

    // MARK: 空态欢迎页（居中问候 + 模式切换 + 推荐大卡）

    private var welcome: some View {
        VStack(spacing: 0) {
            Spacer()
            Text("有什么我能帮你的吗？")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(DSColor.text)
            Text("任务、代码、邮件、服务器，一句话交给我")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textTertiary)
                .padding(.top, 7)
            modeToggle
                .padding(.top, 24)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], alignment: .center, spacing: 12) {
                ForEach(activePrompts, id: \.0) { qp in
                    Button { send(qp.2) } label: {
                        Text(qp.0)
                            .font(.system(size: 12))
                            .foregroundStyle(DSColor.text)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 19, style: .continuous).fill(DSColor.surface))
                            .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(DSColor.border, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(running)
                }
            }
            .padding(.horizontal, 56)
            .padding(.top, 26)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    /// 对话 / 工作模式切换（豆包式分段胶囊）
    private var modeToggle: some View {
        HStack(spacing: 0) {
            ForEach(["对话", "工作"], id: \.self) { m in
                Text(m)
                    .font(.system(size: 12.5, weight: chatMode == m ? .semibold : .regular))
                    .foregroundStyle(chatMode == m ? DSColor.text : DSColor.textTertiary)
                    .frame(width: 96, height: 32)
                    .background {
                        if chatMode == m {
                            Capsule()
                                .fill(DSColor.surface)
                                .shadow(color: Color.black.opacity(0.07), radius: 3, y: 1)
                        }
                    }
                    .contentShape(Capsule())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.15)) { chatMode = m }
                    }
            }
        }
        .padding(2)
        .background(Capsule().fill(DSColor.surfaceAlt))
    }

    // MARK: 消息列表

    /// 内容指纹：任意一条消息的正文/思考/动作、展开状态或运行状态变化都会变，
    /// 用来驱动「有新内容就贴底」，不用在各个更新点手动触发滚动。
    private var contentSignature: String {
        var s = running ? "1" : "0"
        s += "|e\(expandedThinking.count)|a\(actionStates.count)|m\(msgs.count)"
        for m in msgs {
            s += "|\(m.id.uuidString.prefix(6)):\(m.text.count):\(m.thinking.count):\(m.actions.count)"
        }
        return s
    }

    private var chatList: some View {
        GeometryReader { outer in
            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: DSSpacing.md) {
                            ForEach(msgs) { m in
                                if m.role == "user" {
                                    ChiefUserBubble(text: m.text)
                                } else {
                                    ChiefAssistantBubble(
                                        message: m,
                                        running: running,
                                        thinkingExpanded: Binding(
                                            get: { expandedThinking.contains(m.id) },
                                            set: { newValue in
                                                if newValue { expandedThinking.insert(m.id) } else { expandedThinking.remove(m.id) }
                                            }),
                                        actionStates: actionStates,
                                        isLast: msgs.last?.id == m.id,
                                        onExecute: { execute($0) },
                                        onIgnore: { actionStates[$0.id] = "已忽略" },
                                        onSend: { send($0) },
                                        onFocusInput: { inputFocused = true })
                                }
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("bottom")
                                .background(
                                    GeometryReader { g in
                                        Color.clear.preference(
                                            key: ChatBottomKey.self,
                                            value: g.frame(in: .named("chatScroll")).maxY)
                                    }
                                )
                        }
                        .padding(.horizontal, compact ? 16 : DSSpacing.pagePadding)
                        .padding(.vertical, DSSpacing.md)
                    }
                    .coordinateSpace(name: "chatScroll")
                    .onPreferenceChange(ChatBottomKey.self) { y in
                        // 底部标记还在可视区（含少量容差）里 => 视为贴底
                        let pinned = y <= outer.size.height + 24
                        if pinned != atBottom { atBottom = pinned }
                    }
                    .onChange(of: contentSignature) { _ in
                        guard atBottom else { return }
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                    .onChange(of: scrollTarget) { _ in
                        atBottom = true
                        withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                    .onAppear {
                        // 恢复历史对话后直接停在最新一条
                        DispatchQueue.main.async {
                            proxy.scrollTo("bottom", anchor: .bottom)
                            atBottom = true
                        }
                    }

                    if !atBottom && !msgs.isEmpty {
                        Button {
                            atBottom = true
                            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 9, weight: .bold))
                                Text("回到最新")
                                    .font(.system(size: 11))
                            }
                            .foregroundStyle(DSColor.text)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(
                                Capsule().fill(DSColor.surface)
                            )
                            .overlay(Capsule().stroke(DSColor.border, lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.10), radius: 8, y: 2)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, compact ? 16 : DSSpacing.pagePadding)
                        .padding(.bottom, 12)
                        .transition(.opacity)
                    }
                }
            }
        }
    }

    // MARK: 输入大卡片

    private var inputCard: some View {
        ChiefChatInputCard(
            input: $input,
            showCommandPicker: $showCommandPicker,
            statusLine: statusLine,
            running: running,
            compact: compact,
            activePrompts: activePrompts,
            onSend: { send() },
            onSendText: { send($0) },
            onStop: {
                chatTask?.cancel()
                running = false
            },
            onPrefill: { prefill($0) },
            onNewSession: { newSession() },
            inputFocused: $inputFocused)
    }

    // MARK: 会话侧栏（216px，可折叠）

    private var sessionSidebar: some View {
        ChiefSessionSidebar(
            searchText: $searchText,
            renaming: $renaming,
            renameText: $renameText,
            onNewSession: { newSession() },
            onSwitch: { switchSession($0) },
            onDelete: { deleteSession($0) })
    }

    /// 给输入框预填一句话并聚焦（新建任务 / 写邮件入口）
    private func prefill(_ text: String) {
        input = text
        inputFocused = true
    }

    private func switchSession(_ s: ChatSession) {
        guard s.id != store.activeChatId else { return }
        if running { chatTask?.cancel(); running = false }
        store.setActiveChatSession(s.id)
        msgs = []
        actionStates = [:]
        expandedThinking = []
        statusLine = ""
        atBottom = true
        restoreChat()
    }

    private func newSession() {
        if running { chatTask?.cancel(); running = false }
        let id = store.createChatSession(title: "新的对话")
        store.setActiveChatSession(id)
        msgs = []
        actionStates = [:]
        expandedThinking = []
        statusLine = ""
        input = ""
        atBottom = true
        inputFocused = true
    }

    private func deleteSession(_ s: ChatSession) {
        if running { chatTask?.cancel(); running = false }
        store.deleteChatSession(s.id)
        msgs = []
        actionStates = [:]
        expandedThinking = []
        statusLine = ""
        atBottom = true
        restoreChat()
    }

    // MARK: - 发送与 Agent 循环
    //
    // 真 Agent：每轮模型输出 → 自动技能立即执行 → 结果回喂 → 模型继续，最多 3 轮。
    // 确认类动作（写入/不可逆）以卡片呈现，等用户点「执行」。

    private func send(_ prefill: String? = nil) {
        let text = (prefill ?? input)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running else { return }
        if prefill == nil { input = "" }
        statusLine = ""

        msgs.append(ChiefMsg(role: "user", text: text))
        // 首条消息自动命名会话；其余只刷新排序时间
        if let cur = store.chatSessions.first(where: { $0.id == store.activeChatId }) {
            if cur.title == "新的对话" {
                store.touchChatSession(store.activeChatId, title: String(text.prefix(20)))
            } else {
                store.touchChatSession(store.activeChatId)
            }
        }
        persistChat()
        scrollTarget = UUID()
        running = true

        chatTask = Task { await runAgent(userText: text) }
    }

    /// 一轮对话：模型循环交给 ChiefTurn 管道（工具闭环 / 文本动作块回退由内核自己选），
    /// 这里只负责 UI——流式渲染、动作卡、选项卡和消息落库。
    private func runAgent(userText: String) async {
        let assistantId = UUID()
        msgs.append(ChiefMsg(id: assistantId, role: "assistant", text: ""))
        scrollTarget = UUID()

        var hooks = AgentEngine.Hooks()
        hooks.onThinking = { t in
            self.updateMsg(assistantId) { $0.thinking += t }
        }
        hooks.onText = { d in
            self.updateMsg(assistantId) { $0.text += d }
            self.scrollTarget = UUID()
        }
        hooks.onStatus = { s in self.statusLine = s }
        hooks.onToolStart = { _, sum in self.statusLine = "正在执行：" + sum }
        hooks.onToolDone = { a, line in
            self.updateMsg(assistantId) { $0.actions.append(a) }
            self.actionStates[a.id] = line
            self.scrollTarget = UUID()
        }
        hooks.onConfirm = { a in
            self.updateMsg(assistantId) { $0.actions.append(a) }
            self.scrollTarget = UUID()
        }
        hooks.onOptions = { q, opts in
            var m = ChiefMsg(role: "assistant", text: q)
            m.options = opts
            self.msgs.append(m)
            self.persistChat()
            self.scrollTarget = UUID()
        }

        // 历史：去掉刚追加的本轮用户消息与占位助手消息（管道会把本轮输入单独拼进请求，
        // 不去掉会出现同一句话重复两遍，模型容易答非所问）。顺手保留最近 12 条。
        let history = await AgentHistory.build(from: Array(msgs.dropLast(2)), sessionId: store.activeChatId)
        let model = agent.flatMap { $0.model.isEmpty ? nil : $0.model }
        let turn = await ChiefTurn.run(userText: userText, history: history, store: store,
                                       channel: .local, model: model, hooks: hooks,
                                       sessionId: store.activeChatId)

        // 收尾：技能块已在管道里剥离，用最终文本校正一次流式期间显示的原文
        if !turn.text.isEmpty {
            updateMsg(assistantId) { $0.text = turn.text }
        }
        let produced = msgs.first { $0.id == assistantId }?.text ?? ""
        let cards = msgs.first { $0.id == assistantId }?.actions ?? []
        if produced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           cards.isEmpty, !turn.askedUser {
            updateMsg(assistantId) { $0.text = "（模型没有返回内容，可重试或检查服务配置）" }
        }
        if !turn.sedimentedSkills.isEmpty {
            appendAssistant("🆕 已沉淀技能：" + turn.sedimentedSkills.map { "《\($0)》" }.joined(separator: "、")
                            + "\n下次遇到同类场景我会按这套步骤做，可在「AI 助手 → 技能库」里查看和修改。")
        }
        statusLine = ""
        persistChat()
        running = false
    }


    /// 自动技能执行：返回喂给模型的结果文本（实现在 StewardSkillRunner.swift，与技能库共用）
    private func runAutoSkill(_ a: ChiefAction) async -> String {
        if a.kind == "ask_user" { return askUser(a) }
        if a.kind == "run_skill" { return await autoRunSkill(a) }
        return await ChiefSkills.perform(a, store: store)
    }

    /// 选项卡：把问题 + 选项渲染成可点按钮，然后这轮就停住等用户选
    private func askUser(_ a: ChiefAction) -> String {
        let q = (a.args["question"] ?? "").trimmingCharacters(in: .whitespaces)
        let raw = a.args["options"] ?? ""
        let opts = raw
            .split(whereSeparator: { ",，、;；/|\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(6)
            .map { String($0) }
        var m = ChiefMsg(role: "assistant", text: q.isEmpty ? "需要你确认一下：" : q)
        m.options = opts
        msgs.append(m)
        persistChat()
        scrollTarget = UUID()
        return "已向用户展示选项卡（\(opts.isEmpty ? "纯提问" : opts.joined(separator: " / "))），等待用户选择，本轮到此为止。"
    }

    /// 技能执行：把沉淀的技能真正跑一遍（步骤 + 动作白名单 + 可选任务模板）
    private func autoRunSkill(_ a: ChiefAction) async -> String {
        let key = (a.args["skill"] ?? "").trimmingCharacters(in: .whitespaces)
        let pool = store.stewardSkills.filter { $0.enabled == 1 }
        guard !key.isEmpty else {
            return "❌ 缺少技能名，现有技能：" + (pool.isEmpty ? "（技能库是空的）" : pool.map { "《\($0.name)》" }.joined(separator: "、"))
        }
        let matched = pool.first { $0.name == key || $0.slug == key }
            ?? pool.first { $0.name.contains(key) || key.contains($0.name) }
        guard let skill = matched else {
            return "❌ 没找到技能「\(key)」，现有：" + pool.map { "《\($0.name)》" }.joined(separator: "、")
        }
        let input = (a.args["input"] ?? "").trimmingCharacters(in: .whitespaces)
        let out = await SkillRunner.run(skill, input: input, store: store)
        var text = out.ok ? out.text : "（技能跑完没有产生结论，可补充具体要求后重试）"
        if !out.trace.isEmpty {
            text += "\n\n---\n**执行轨迹**\n" + out.trace.map { "- " + $0 }.joined(separator: "\n")
        }
        return "✅ 技能《\(skill.name)》执行完成：\n\n" + text
    }

    // MARK: 确认类动作执行（用户点卡片）

    private func execute(_ action: ChiefAction) {
        if action.isAuto {
            actionStates[action.id] = "⏳ 执行中…"
            let id = action.id
            Task {
                let r = await runAutoSkill(action)
                actionStates[id] = r.split(separator: "\n").first.map(String.init) ?? "✅ 已执行"
                persistChat()
            }
            return
        }
        actionStates[action.id] = "⏳ 执行中…"
        let id = action.id
        Task {
            let r = await ChiefExecutor.performAsync(action, store: store)
            actionStates[id] = r.split(separator: "\n").first.map(String.init) ?? r
            persistChat()
        }
    }

    private func updateMsg(_ id: UUID, _ mutate: @escaping (inout ChiefMsg) -> Void) {
        if let idx = msgs.firstIndex(where: { $0.id == id }) {
            mutate(&msgs[idx])
        }
    }

    /// 追加一条系统侧助手消息（技能沉淀提示、读信正文等）
    private func appendAssistant(_ text: String) {
        msgs.append(ChiefMsg(role: "assistant", text: text))
        persistChat()
        scrollTarget = UUID()
    }

    // MARK: 对话持久化（切页面 / 重启不丢）

    /// 全量保存当前会话的对话（含动作卡、执行回执、选项卡）到本地库
    private func persistChat() {
        guard store.activeChatId != 0 else { return }
        let entries: [(role: String, text: String, actionsJSON: String)] = msgs.suffix(60).map { m in
            var payload: [String: Any] = [:]
            if !m.actions.isEmpty {
                payload["actions"] = m.actions.map { a -> [String: Any] in
                    var o: [String: Any] = ["kind": a.kind, "args": a.args]
                    if let r = actionStates[a.id] { o["result"] = r }
                    return o
                }
            }
            if !m.options.isEmpty { payload["options"] = m.options }
            var json = ""
            if !payload.isEmpty, let data = try? JSONSerialization.data(withJSONObject: payload) {
                json = String(data: data, encoding: .utf8) ?? ""
            }
            return (role: m.role, text: m.text, actionsJSON: json)
        }
        store.saveChat(session: store.activeChatId, items: entries)
    }

    /// 进入页面 / 切换会话时恢复该会话的对话
    private func restoreChat() {
        guard msgs.isEmpty, store.activeChatId != 0 else { return }
        let entries = store.loadChat(session: store.activeChatId)
        guard !entries.isEmpty else { return }
        var restored: [ChiefMsg] = []
        for e in entries {
            var actions: [ChiefAction] = []
            var options: [String] = []
            if let data = e.actionsJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                // 新格式：{"actions":[…],"options":[…]}；老格式：直接是 actions 数组
                let arr: [[String: Any]]
                if let dict = obj as? [String: Any] {
                    arr = dict["actions"] as? [[String: Any]] ?? []
                    options = dict["options"] as? [String] ?? []
                } else {
                    arr = obj as? [[String: Any]] ?? []
                }
                for o in arr {
                    guard let kind = o["kind"] as? String else { continue }
                    let a = ChiefAction(kind: kind, args: o["args"] as? [String: String] ?? [:])
                    actions.append(a)
                    if let r = o["result"] as? String { actionStates[a.id] = r }
                }
            }
            restored.append(ChiefMsg(role: e.role, text: e.text, actions: actions, options: options))
        }
        msgs = restored
    }

    // MARK: 首页入口 prefill（点首页卡片自动发送）

    private func consumePrefill() {
        guard let text = app.assistantPrefill, !text.isEmpty, !running else { return }
        app.assistantPrefill = nil
        send(text)
    }

    // MARK: 键盘：↩ 发送，⇧↩ 换行（跟微信 / Slack 一致；⌘↩ 也发送）

    private func installSendShortcut() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            // ⌘N 新建会话
            if e.keyCode == 45, e.modifierFlags.contains(.command), !e.modifierFlags.contains(.shift) {
                newSession()
                return nil
            }
            let isReturn = e.keyCode == 36 || e.keyCode == 76
            guard isReturn, inputFocused else { return e }
            // 中文输入法候选未落字时放行：回车留给输入法确认候选词
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.hasMarkedText() {
                return e
            }
            // ⇧↩ 换行：放行，交给文本框插入换行
            if e.modifierFlags.contains(.shift) { return e }
            // ↩ / ⌘↩ 发送（空内容或正在生成时 send() 自己会拦）
            send()
            return nil
        }
    }

    private func removeSendShortcut() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }
}
