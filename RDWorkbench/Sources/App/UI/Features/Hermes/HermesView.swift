// Hermes 原生面板：会话 + 定时任务。所有 AI 能力由本机 Hermes 提供，这里只负责交互。
//
// 维护注意：
// - 会话/消息/任务全部走 HermesAPIClient，不在 Swift 里另造 agent 逻辑；
// - 流式输出与工具进度由 HermesStore 合并，UI 只读状态；
// - 审批卡必须显示命令原文（Hermes 已做脱敏）并回传 request_id。

import SwiftUI

struct HermesView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var store = HermesStore()

    var body: some View {
        DSPageScaffold(
            title: "Hermes",
            subtitle: "对话 · 技能 · 记忆 · 全天候",
            actions: AnyView(
                HStack(spacing: 8) {
                    DSSegment(items: HermesStore.Tab.allCases.map { $0.rawValue }, selection: Binding(
                        get: { store.tab.rawValue },
                        set: { v in
                            guard let t = HermesStore.Tab(rawValue: v) else { return }
                            store.tab = t
                            if t == .jobs { Task { await store.loadJobs() } }
                        }
                    ))
                    .frame(width: 180)
                    Button {
                        Task {
                            await store.loadSessions()
                            await store.loadJobs()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.dsSecondary)
                    .frame(width: 34)
                    .help("刷新")
                }
            ),
            scrollEnabled: false
        ) {
            VStack(spacing: 0) {
                statusBar
                if store.apiKeyMissing {
                    missingKeyView
                } else if store.gatewayDown {
                    gatewayDownView
                } else {
                    content
                }
            }
        }
        .task {
            store.orgName = app.store.currentOrgName
            store.orgIsPersonal = app.store.currentOrg?.isPersonal ?? true
            await store.load()
        }
        // 切工作空间：会话列表与当前对话都切到该空间（各聊各的）
        .onReceive(NotificationCenter.default.publisher(for: .wbOrgChanged)) { _ in
            Task {
                await store.applyOrg(name: app.store.currentOrgName,
                                     isPersonal: app.store.currentOrg?.isPersonal ?? true)
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(store.gatewayDown ? DSColor.danger : (store.errorText == nil ? DSColor.success : DSColor.warning))
                .frame(width: 7, height: 7)
            Text(store.gatewayDown ? "Hermes 未运行" : "本机 API · 对话/技能/记忆都在 Hermes")
                .font(.system(size: 11))
                .foregroundStyle(store.gatewayDown ? DSColor.dangerText : DSColor.textMuted)
            if store.gatewayDown {
                Button {
                    store.startGateway()
                } label: {
                    if store.startingGateway {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("启动 Hermes", systemImage: "power")
                    }
                }
                .buttonStyle(.borderless)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var content: some View {
        switch store.tab {
        case .chat:
            HermesChatView(store: store)
        case .jobs:
            HermesJobsView(store: store)
        }
    }

    private var gatewayDownView: some View {
        VStack(spacing: 12) {
            Image(systemName: "bolt.slash")
                .font(.system(size: 28))
                .foregroundStyle(DSColor.danger)
            Text("Hermes 网关没有运行")
                .font(DSFont.bodyStrong)
            Text("会话和定时任务都依赖本机 gateway（127.0.0.1:8642）。启动后会自动刷新。")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
            if store.startingGateway {
                ProgressView("正在启动 Hermes…")
            } else {
                DSButton(title: "启动 Hermes", icon: "power", kind: .primary, height: 36) {
                    store.startGateway()
                }
            }
            if let error = store.errorText {
                Text(error)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.dangerText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var missingKeyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "key.slash")
                .font(.system(size: 28))
                .foregroundStyle(DSColor.warning)
            Text("没有找到 Hermes API Key")
                .font(DSFont.bodyStrong)
            Text("在 ~/.hermes/.env 里配置 API_SERVER_ENABLED=true 与 API_SERVER_KEY，然后重启 hermes gateway。")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 会话

private struct HermesChatView: View {
    @ObservedObject var store: HermesStore
    @State private var draft = ""
    @State private var search = ""
    @State private var renaming: HermesSession?
    @State private var renameText = ""
    @State private var deleting: HermesSession?
    @FocusState private var inputFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(DSColor.divider)
            chatPane
        }
        .alert("重命名会话", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("标题", text: $renameText)
            Button("保存") {
                if let session = renaming {
                    Task { await store.rename(session, to: renameText) }
                }
                renaming = nil
            }
            Button("取消", role: .cancel) { renaming = nil }
        } message: {
            Text("只改显示标题，不影响 Hermes 的记忆。")
        }
        .confirmationDialog(
            "删除会话「\(deleting?.displayTitle ?? "")」？",
            isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let session = deleting {
                    Task { await store.delete(session) }
                }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text("会话与消息会从 Hermes 删除，不可恢复。")
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("会话")
                    .font(DSFont.captionStrong)
                    .foregroundStyle(DSColor.textSecondary)
                Spacer()
                Button {
                    Task { await store.newSession() }
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(DSColor.primary)
                .help("新建会话")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(DSColor.textTertiary)
                TextField("搜索会话", text: $search)
                    .textFieldStyle(.plain)
                    .font(DSFont.caption)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(DSColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(DSColor.borderSoft, lineWidth: 1)
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            Divider().overlay(DSColor.divider)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(visibleSessions) { session in
                        Button {
                            Task { await store.open(session) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.displayTitle)
                                    .font(DSFont.captionStrong)
                                    .foregroundStyle(store.activeSessionID == session.id ? DSColor.primary : DSColor.text)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(relativeTime(session.lastActive))
                                    if let count = session.messageCount, count > 0 {
                                        Text("\(count) 条")
                                    }
                                }
                                .font(.system(size: 10))
                                .foregroundStyle(DSColor.textMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                    .fill(store.activeSessionID == session.id ? DSColor.primarySoft : .clear)
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("重命名") {
                                renameText = session.displayTitle
                                renaming = session
                            }
                            Button("删除", role: .destructive) {
                                deleting = session
                            }
                        }
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 220)
        .background(DSColor.surfaceAlt)
    }

    private var visibleSessions: [HermesSession] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.sessions }
        return store.sessions.filter {
            $0.displayTitle.localizedCaseInsensitiveContains(query)
                || ($0.preview ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    private var chatPane: some View {
        VStack(spacing: 0) {
            if store.activeSession == nil {
                emptyChat
            } else {
                messageList
            }
            if let error = store.errorText {
                errorBanner(error)
            }
            if let approval = store.pendingApproval {
                approvalCard(approval)
            }
            inputBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyChat: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: 28))
                .foregroundStyle(DSColor.textTertiary)
            Text("选一个会话，或新建一个")
                .font(DSFont.body)
                .foregroundStyle(DSColor.textMuted)
            DSButton(title: "新建会话", icon: "plus", kind: .secondary, height: 34) {
                Task { await store.newSession() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(store.messages.filter(\.isVisible)) { message in
                        messageRow(message)
                            .id(message.id)
                    }
                    if store.running {
                        runningBubble
                            .id("running")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(20)
            }
            .onChange(of: store.messages.count) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: store.streamingText) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: store.toolLines.count) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    private func messageRow(_ message: HermesMessage) -> some View {
        HStack {
            if message.role == "user" { Spacer(minLength: 60) }
            Group {
                if message.role == "user" {
                    Text(message.content ?? "")
                        .font(DSFont.body)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(DSColor.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    MarkdownView(text: message.content ?? "", size: 13)
                        .padding(12)
                        .background(DSColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(DSColor.borderSoft, lineWidth: 1)
                        )
                }
            }
            .frame(maxWidth: message.role == "user" ? 520 : 760, alignment: .leading)
            if message.role != "user" { Spacer(minLength: 40) }
        }
    }

    private var runningBubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !store.streamingText.isEmpty {
                MarkdownView(text: store.streamingText, size: 13)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Hermes 正在处理…")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textMuted)
                }
            }
            if !store.toolLines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(store.toolLines.suffix(8).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(DSFont.mono)
                            .foregroundStyle(DSColor.textMuted)
                            .lineLimit(2)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DSColor.surfaceAlt)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(12)
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(DSColor.borderSoft, lineWidth: 1)
        )
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(DSColor.warning)
            Text(text)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textSecondary)
                .lineLimit(3)
            Spacer()
            Button {
                store.errorText = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(DSColor.warningSoft)
    }

    private func approvalCard(_ approval: HermesEvent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(DSColor.warning)
                Text("需要你确认")
                    .font(DSFont.captionStrong)
                Spacer()
            }
            if let description = approval.description, !description.isEmpty {
                Text(description)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textSecondary)
            }
            if let command = approval.command, !command.isEmpty {
                Text(command)
                    .font(DSFont.mono)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DSColor.surfaceAlt)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            HStack(spacing: 8) {
                ForEach(approval.choices ?? ["once", "deny"], id: \.self) { choice in
                    Button(approvalLabel(choice)) {
                        store.approve(choice)
                    }
                    .buttonStyle(.bordered)
                    .tint(choice == "deny" ? DSColor.danger : DSColor.primary)
                    .controlSize(.small)
                }
                Spacer()
            }
        }
        .padding(12)
        .background(DSColor.warningSoft)
        .overlay(alignment: .top) { Divider().overlay(DSColor.warning.opacity(0.4)) }
    }

    private func approvalLabel(_ choice: String) -> String {
        switch choice {
        case "once": return "允许一次"
        case "session": return "本次会话都允许"
        case "always": return "始终允许"
        case "deny": return "拒绝"
        default: return choice
        }
    }

    private var inputBar: some View {
        VStack(spacing: 8) {
            Divider().overlay(DSColor.divider)
            HStack(alignment: .bottom, spacing: 10) {
                TextField("问 Hermes…（Enter 发送，Shift+Enter 换行）", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(DSFont.body)
                    .lineLimit(1...6)
                    .focused($inputFocused)
                    .onSubmit(sendDraft)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(DSColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                            .stroke(DSColor.border, lineWidth: 1)
                    )

                if store.running {
                    Button {
                        store.stop()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(DSColor.danger)
                            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("停止")
                } else {
                    Button(action: sendDraft) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(draft.trimmingCharacters(in: .whitespaces).isEmpty ? DSColor.textTertiary : DSColor.primary)
                            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("发送")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .padding(.top, 10)
        }
        .background(DSColor.surface)
    }

    private func sendDraft() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !store.running else { return }
        draft = ""
        store.send(text)
    }

    private func relativeTime(_ timestamp: Double?) -> String {
        guard let timestamp else { return "" }
        let date = Date(timeIntervalSince1970: timestamp)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
