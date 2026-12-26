import SwiftUI

// 服务器控制台：AI 运维（AI 自己登录采集出报告）与「终端」（手敲命令 + 下方 SFTP 传文件）两个分区。
// 数据来源：SSHSession（持久会话）、Store.servers / commands；AI 部分交给 OpsAIPanel 子视图。
// 维护注意：默认停在 AI 运维，不白开 SSH 会话，切到终端才 bootstrap；onDisappear 必须 terminate，
//          否则离开页面后连接会挂着。流式输出 appendStream 会做行合并并在超过 900 行时截断。

// MARK: - 终端

struct TerminalLine: Identifiable {
    enum Kind { case system, command, output, stream, success, error, info }
    let id = UUID()
    var text: String
    var kind: Kind
}

/// 终端页的两个分区：AI 运维 = AI 自己连服务器干活（默认）；终端 = 用户自己的命令行 + SFTP
enum ConsoleTab: String, CaseIterable, Identifiable {
    case ai = "AI 运维"
    case terminal = "终端"
    var id: String { rawValue }
    var icon: String { self == .terminal ? "terminal" : "sparkles" }
}

struct ServerConsoleView: View {
    @EnvironmentObject var store: Store
    let server: ServerItem
    let onBack: () -> Void

    @State private var session = SSHSession()
    @State private var lines: [TerminalLine] = []
    @State private var mergeNext = false
    @State private var scrollTick = 0
    @State private var input = ""
    @State private var sessionState = "连接中"
    @State private var everConnected = false
    @State private var bootstrapDone = false
    @State private var showHistory = false
    /// 打开服务器先进 AI 运维（AI 自己登录采集出报告）；要手敲命令再切「终端」
    @State private var tab: ConsoleTab
    @FocusState private var inputFocused: Bool

    /// startTab：从列表的「打开终端」进来时直接落终端页；nil 时沿用旧的启动参数口径。
    init(server: ServerItem, startTab: ConsoleTab? = nil, onBack: @escaping () -> Void) {
        self.server = server
        self.onBack = onBack
        let argTerminal = CommandLine.arguments.contains("--ops-tab=terminal")
        _tab = State(initialValue: startTab ?? (argTerminal ? .terminal : .ai))
    }

    private let bg = Color(red: 0.043, green: 0.043, blue: 0.055)
    private let head = Color(red: 0.075, green: 0.075, blue: 0.086)
    private let line = Color(red: 0.153, green: 0.153, blue: 0.168)

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.md) {
            topBar
            infoStrip
            if tab == .terminal {
                // 上：命令行；下：SFTP 文件面板（可拖动分隔条调整高度）
                VSplitView {
                    terminal.frame(minHeight: 200)
                    SFTPPanel(server: server)
                        .environmentObject(store)
                        .frame(minHeight: 160, idealHeight: 230)
                }
            } else {
                OpsAIPanel(server: server) { showHistory = true }
            }
        }
        .padding(.horizontal, V3Metric.pagePadH)
        .padding(.top, V3Metric.pagePadTop)
        .padding(.bottom, V3Metric.pagePadBottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task {
            // 默认停在 AI 运维，不白开 SSH 会话；切到终端才连
            if tab == .terminal { bootstrap() }
        }
        .onChange(of: tab) { new in
            if new == .terminal { bootstrap() }
        }
        .onDisappear { session.terminate() }
        .sheet(isPresented: $showHistory) {
            ServerHistorySheet(server: server).environmentObject(store)
        }
    }

    // MARK: 顶栏

    private var topBar: some View {
        V3StatusRail {
            V3IconButton("chevron.left") { onBack() }
                .help("返回服务器列表")
            V3LeadPill(server.name)
            V3SegmentedControl(options: ConsoleTab.allCases, selection: $tab) { $0.rawValue }
            Spacer()
            if tab == .terminal {
                HStack(spacing: 6) {
                    Circle()
                        .fill(sessionTint)
                        .frame(width: 7, height: 7)
                    Text(sessionState)
                        .font(V3Font.captionStrong)
                        .foregroundStyle(sessionTint)
                }
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(V3Color.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(V3Color.line, lineWidth: 1))
                .shadow(color: V3Color.shadowTask, radius: 4, x: 0, y: 2)
            }
            V3Button("操作记录", systemName: "clock.arrow.circlepath", kind: .secondary) {
                showHistory = true
            }
            if tab == .terminal {
                V3Button("清屏", systemName: "eraser", kind: .secondary) {
                    lines.removeAll()
                    mergeNext = false
                    append("· 屏幕已清空 ·", .system)
                }
                .disabled(!session.isAlive)
            }
            V3Button("断开连接", systemName: "bolt.horizontal.circle", kind: .secondary) {
                session.terminate()
                onBack()
            }
        }
    }

    private var sessionTint: Color {
        sessionState == "连接中" ? V3Color.warning
            : (sessionState == "已连接" ? V3Color.success : V3Color.danger)
    }

    // MARK: 信息条

    private var infoStrip: some View {
        HStack(spacing: 34) {
            infoItem("目标服务器", server.name, mono: true)
            infoItem("地址", Store.endpoint(server), mono: true)
            infoItem("连接方式", Store.loginLabel(server), mono: true)
            infoItem("分组", server.groupName.isEmpty ? "未分组" : server.groupName)
            infoItem("上次连接", server.lastCheck.isEmpty ? "尚未连接" : DateUtil.relative(server.lastCheck))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3SolidCard()
    }

    private func infoItem(_ label: String, _ value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(V3Font.caption).foregroundStyle(V3Color.text3)
            Text(value)
                .font(mono ? V3Font.num(12, .medium) : V3Font.captionStrong)
                .foregroundStyle(V3Color.text)
                .lineLimit(1)
        }
    }

    // MARK: 终端面板

    private var terminal: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: 10, height: 10)
                Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: 10, height: 10)
                Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 10, height: 10)
                Text("\(server.user)@\(server.name): ~")
                    .font(DSFont.mono)
                    .foregroundStyle(Color(white: 0.62))
                Spacer()
                Text("ssh · UTF-8")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Color(white: 0.42))
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(head)
            .overlay(Rectangle().fill(line).frame(height: 1), alignment: .bottom)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(lines) { l in
                            Text(l.text)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(color(for: l.kind))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(l.id)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .onChange(of: scrollTick) { _ in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 8) {
                Text("ssh>")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(red: 0.24, green: 0.76, blue: 0.42))
                TextField("输入命令，回车在远端执行（cd / 别名 / 管道全程生效）", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(white: 0.94))
                    .focused($inputFocused)
                    .onSubmit { submitInput() }
                Button {
                    session.sendInterrupt()
                    append("· 已发送 Ctrl+C ·", .system)
                } label: {
                    Text("^C")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(white: 0.72))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Color(white: 0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!session.isAlive)
                .help("中断当前命令（Ctrl+C）")
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(head)
            .overlay(Rectangle().fill(line).frame(height: 1), alignment: .top)
        }
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .stroke(line, lineWidth: 1)
        )
        .frame(maxHeight: .infinity)
        .onTapGesture { inputFocused = true }
    }

    private func color(for kind: TerminalLine.Kind) -> Color {
        switch kind {
        case .system: return Color(white: 0.5)
        case .command: return Color(white: 0.96)
        case .output, .stream: return Color(white: 0.78)
        case .success: return Color(red: 0.28, green: 0.84, blue: 0.55)
        case .error: return Color(red: 1, green: 0.45, blue: 0.42)
        case .info: return Color(red: 0.45, green: 0.68, blue: 1)
        }
    }

    // MARK: 执行（持久会话）

    private func append(_ text: String, _ kind: TerminalLine.Kind) {
        lines.append(TerminalLine(text: text, kind: kind))
        scrollTick += 1
    }

    /// 流式追加：上一段未换行则并入最后一行
    private func appendStream(_ chunk: String) {
        let endsWithNL = chunk.hasSuffix("\n")
        let segs = chunk.components(separatedBy: "\n")
        for (i, seg) in segs.enumerated() {
            let isLast = (i == segs.count - 1)
            if i == 0 && mergeNext {
                if !lines.isEmpty { lines[lines.count - 1].text += seg }
            } else {
                if isLast && seg.isEmpty && endsWithNL { break }
                lines.append(TerminalLine(text: seg, kind: .stream))
            }
        }
        mergeNext = !endsWithNL
        if lines.count > 900 { lines.removeFirst(lines.count - 600) }
        scrollTick += 1
    }

    private func bootstrap() {
        guard !bootstrapDone else { return }
        bootstrapDone = true
        append("· 正在建立持久会话 \(server.user)@\(server.host)…", .system)
        session.onOutput = { chunk in
            appendStream(chunk)
        }
        session.onState = { state in
            switch state {
            case .connecting:
                sessionState = "连接中"
            case .connected:
                everConnected = true
                sessionState = "已连接"
                append("· 已建立持久终端会话，输入命令，cd / 别名全程生效", .system)
                store.updateServerStatus(server.id, "可连接")
            case .closed(let reason):
                let failed = !everConnected
                sessionState = failed ? "连接失败" : "已断开"
                append("· \(reason)", failed ? .error : .system)
                if failed {
                    append("· 排查顺序：主机可达 → 端口开放 → 密码 / 私钥认证 → 用户有权限", .system)
                    store.updateServerStatus(server.id, "连接失败")
                }
            }
            scrollTick += 1
        }
        session.start(server: server)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { inputFocused = true }
    }

    private func submitInput() {
        let cmd = input
        input = ""
        guard session.isAlive else { return }
        session.send(cmd.isEmpty ? "\n" : cmd + "\n")
        let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { record(trimmed, source: "manual") }
    }

    private func record(_ command: String, source: String) {
        store.addServerCommand(ServerCommand(
            serverId: server.id,
            serverName: server.name,
            command: command,
            output: "（持久会话执行，输出见终端）",
            exitCode: -1,
            duration: 0,
            source: source
        ))
    }
}
