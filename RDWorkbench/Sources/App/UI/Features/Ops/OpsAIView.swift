import SwiftUI

// MARK: - AI 运维面板
//
// 分工原则（重要）：
//   终端 = 用户自己的命令行，只有人敲命令，不出现任何 AI 按钮。
//   AI 运维 = 点 Agent 卡片后，AI 自己连服务器采集数据 → 自己分析 → 输出报告。
//   两者互不干扰：AI 执行不占用终端，也不会把命令塞进用户的终端里。
//
// 联动约定：
//   - Agent 配置（提示词 / 模型 / 采集命令）全部来自「AI 助手 → 运维」，这里只负责运行；
//   - 分析调用走 AgentRunner.streamCustom：和「AI 助手」页同一套 prompt/model 解析与 ai_runs 留痕，
//     运行历史里能看到 模型 / tokens / 耗时，失败也会留一条「❌ 原因」；
//   - 采集全失败（连不上 / 认证失败 / 全部超时）不把错误喂模型，直接给明确结论，省一次 token。

enum OpsAIPhase: Equatable {
    case idle
    case collecting
    case analyzing
    case done
    case failed(String)

    var busy: Bool { self == .collecting || self == .analyzing }
}

struct OpsCollectedItem: Identifiable {
    let id = UUID()
    let command: String
    let output: String
    let exitCode: Int32
    let duration: Double
    /// SSH 命令超时（进程被终止），与「命令自己返回非 0」要分开显示
    var timedOut: Bool = false
}

struct OpsAIPanel: View {
    @EnvironmentObject var store: Store
    let server: ServerItem
    let onOpenHistory: () -> Void

    @State private var phase: OpsAIPhase = .idle
    @State private var activeId: String = ""
    @State private var activeName: String = ""
    @State private var stepText: String = ""
    @State private var report: String = ""
    @State private var collected: [OpsCollectedItem] = []
    @State private var showRaw = false
    @State private var modelUsed = ""
    @State private var tokens = 0
    @State private var elapsed: Double = 0
    @State private var focusNote = ""
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: DSSpacing.md) {
            agentList
                .frame(width: 252)
            reportPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 运维 Agent 全部来自「AI 助手 → 运维」，这里只做运行
    private var opsAgents: [AgentItem] {
        store.agents(in: "ops").filter { $0.enabled == 1 }
    }

    // MARK: 左侧：Agent 卡片

    private var agentList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("运维 Agent")
                    .font(DSFont.captionStrong)
                    .foregroundStyle(DSColor.text)
                Spacer()
            }

            VStack(spacing: 8) {
                if opsAgents.isEmpty {
                    EmptyHint(text: "还没有启用的运维 Agent，去「AI 助手 → 运维」新建或打开", icon: "server.rack")
                }
                ForEach(opsAgents) { a in
                    agentCard(a)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 6) {
                Text("补充关注点（可选）")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DSColor.textTertiary)
                TextField("如：重点看磁盘和最近登录", text: $focusNote)
                    .wbTextField()
            }
        }
        .padding(16)
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .stroke(DSColor.borderSoft, lineWidth: 1)
        )
    }

    private func agentCard(_ a: AgentItem) -> some View {
        let active = activeId == a.slug && phase.busy
        return Button {
            trigger(a)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: a.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(active ? DSColor.primaryHover : DSColor.primary)
                    .frame(width: 18)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(a.name)
                            .font(DSFont.captionStrong)
                            .foregroundStyle(DSColor.text)
                        if active {
                            ProgressView().controlSize(.mini).scaleEffect(0.7)
                        }
                    }
                    Text(a.hint.isEmpty ? a.category : a.hint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(DSColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(active ? DSColor.primarySoft : DSColor.surfaceAlt)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                    .stroke(active ? DSColor.primaryBorder : DSColor.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(phase.busy)
        .opacity(phase.busy && !active ? 0.5 : 1)
    }

    // MARK: 右侧：报告区

    private var reportPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(activeName.isEmpty ? "AI 运维报告" : activeName)
                    .font(DSFont.h3)
                    .foregroundStyle(DSColor.text)
                phasePill
                Spacer()
                if case .done = phase {
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(report, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
                    } label: {
                        Label(copied ? "已复制" : "复制报告", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.dsSecondary)

                    if let agent = opsAgents.first(where: { $0.slug == activeId }) {
                        Button {
                            trigger(agent)
                        } label: {
                            Label("重新分析", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.dsSecondary)
                    }
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 56)
            .background(DSColor.surface)
            .overlay(Rectangle().fill(DSColor.divider).frame(height: 1), alignment: .bottom)

            if case .idle = phase {
                DSEmptyState(
                    systemName: "sparkles",
                    title: "选一个 Agent，让 AI 自己去干活",
                    message: "AI 会在后台登录 \(server.host) 采集数据、独立分析，然后把报告给你。终端保持干净，不被打扰。"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            progressBlock

                            if !collected.isEmpty {
                                rawBlock
                            }

                            if !report.isEmpty {
                                MarkdownView(text: report)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else if case .analyzing = phase {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("正在生成报告…").font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                                }
                            }

                            if case .failed(let msg) = phase {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(DSColor.dangerText)
                                        .font(.system(size: 12))
                                    Text(msg)
                                        .font(DSFont.caption)
                                        .foregroundStyle(DSColor.dangerText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(DSColor.dangerSoft)
                                .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
                            }

                            if case .done = phase {
                                HStack(spacing: 12) {
                                    Text("模型 \(modelUsed)")
                                    Text(tokens > 0 ? "tokens \(tokens)" : "tokens 未回传")
                                    Text("耗时 \(String(format: "%.1f", elapsed))s")
                                    Spacer()
                                }
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(DSColor.textTertiary)
                            }

                            Color.clear.frame(height: 1).id("ai-bottom")
                        }
                        .padding(20)
                    }
                    .onChange(of: report) { _ in
                        proxy.scrollTo("ai-bottom", anchor: .bottom)
                    }
                }
            }
        }
        .background(DSColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .stroke(DSColor.borderSoft, lineWidth: 1)
        )
    }

    private var phasePill: some View {
        let (text, fg, bg): (String, Color, Color) = {
            switch phase {
            case .idle: return ("待命", DSColor.textMuted, DSColor.divider)
            case .collecting: return ("采集中", DSColor.infoText, DSColor.infoSoft)
            case .analyzing: return ("分析中", DSColor.warningText, DSColor.warningSoft)
            case .done: return ("报告已生成", DSColor.successText, DSColor.successSoft)
            case .failed: return ("失败", DSColor.dangerText, DSColor.dangerSoft)
            }
        }()
        return Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(fg)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(bg)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var progressBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            if phase.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(stepText)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                        .lineLimit(1)
                }
            }
            if case .done = phase {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(DSColor.successText)
                    Text("已采集 \(collected.count) 项数据 · \(activeName)")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textMuted)
                }
            }
        }
    }

    private var rawBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.12)) { showRaw.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: showRaw ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                    Text("采集明细 · \(collected.count) 条命令")
                        .font(.system(size: 11))
                }
                .foregroundStyle(DSColor.textMuted)
            }
            .buttonStyle(.plain)

            if showRaw {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(collected) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("$ \(c.command)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(DSColor.textSecondary)
                                    .lineLimit(2)
                                Spacer()
                                Text(c.timedOut ? "超时" : (c.exitCode == 0 ? "exit 0" : "exit \(c.exitCode)"))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(c.timedOut ? DSColor.warningText
                                                     : (c.exitCode == 0 ? DSColor.successText : DSColor.dangerText))
                            }
                            Text(String(c.output.prefix(1200)))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(DSColor.textTertiary)
                                .lineLimit(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(DSColor.surfaceAlt)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
    }

    // MARK: 执行流程

    private func trigger(_ a: AgentItem) {
        let cmds = a.commandList
        if cmds.isEmpty {
            onOpenHistory()
            return
        }
        guard !phase.busy else { return }
        activeId = a.slug
        activeName = a.name
        report = ""
        collected = []
        showRaw = false
        tokens = 0
        elapsed = 0
        modelUsed = ""
        phase = .collecting
        let note = focusNote.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            // 1) AI 自己连服务器采集（与终端无关，走独立的一次性会话）
            var dump = ""
            var anyConnectFail = false
            for (i, cmd) in cmds.enumerated() {
                stepText = "采集 \(i + 1)/\(cmds.count)：\(cmd.prefix(34))…"
                let r = await SSHClient.run(server, command: cmd, timeout: 30)
                if r.exitCode == 255 { anyConnectFail = true }
                collected.append(OpsCollectedItem(command: cmd, output: r.output,
                                                  exitCode: r.exitCode, duration: r.duration,
                                                  timedOut: r.timedOut))
                // 超时 / 连接失败要在数据里标出来：模型据此写「本次未采集」，别把空输出当正常
                let status = r.timedOut ? "【命令超时，连接已中断】" : "exit=\(r.exitCode)"
                dump += "\n[$ \(cmd)]\n\(status)\n\(r.output.isEmpty ? "（无输出）" : r.output)\n"
                store.addServerCommand(ServerCommand(
                    serverId: server.id, serverName: server.name, command: cmd,
                    output: String(r.output.prefix(6000)), exitCode: Int(r.exitCode),
                    duration: r.duration, source: "ai"))
            }
            // 这次采集本身就是一次主动连接，顺手把状态更新掉
            store.updateServerStatus(server.id, anyConnectFail ? "连接失败" : "可连接")

            // 采集全失败（连不上 / 认证失败 / 全部超时）：先给明确结论，不把错误输出喂给模型浪费 token
            let allFatal = collected.allSatisfy { $0.exitCode == 255 || $0.exitCode == -1 || $0.timedOut }
            if allFatal {
                let first = collected.first?.output ?? ""
                stepText = ""
                phase = .failed("SSH 采集全部失败，未调用模型："
                                + (first.isEmpty ? "请检查主机、端口与账号权限" : String(first.prefix(160))))
                return
            }

            // 2) 交给模型分析：prompt/model 由 Agent 配置决定，运行记录由 AgentRunner 统一写
            phase = .analyzing
            stepText = "AI 正在分析 \(collected.count) 项采集数据…"
            do {
                let outcome = try await AgentRunner.streamCustom(
                    slug: a.slug,
                    user: buildPrompt(a, dump: dump, note: note),
                    store: store,
                    fallbackSystem: Self.systemPrompt,
                    onText: { partial in report = partial })
                elapsed = outcome.duration
                tokens = outcome.tokens
                modelUsed = outcome.model
                if outcome.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    phase = .failed("模型返回为空，可到「AI 助手 → 服务配置」把 max_tokens 调大后重试")
                } else {
                    phase = .done
                    store.addServerCommand(ServerCommand(
                        serverId: server.id, serverName: server.name,
                        command: "AI 分析 · \(a.name)",
                        output: String(outcome.content.prefix(6000)), exitCode: 0,
                        duration: elapsed, source: "ai-report"))
                }
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func buildPrompt(_ a: AgentItem, dump: String, note: String) -> String {
        var s = """
        服务器：\(server.name)（\(Store.endpoint(server))，登录用户 \(server.user)，认证方式 \(Store.loginLabel(server))）
        采集项：\(a.name)
        采集时间：\(DateUtil.now())
        本次附加关注点：\(note.isEmpty ? "无" : note)

        ==== 采集数据开始 ====
        \(dump)
        ==== 采集数据结束 ====
        """
        if dump.count > 24000 { s = String(s.prefix(24000)) + "\n（数据过长已截断）" }
        return s
    }

    static let systemPrompt = """
    你是一名资深 Linux 运维工程师（SRE），正在给一位开发者出具服务器巡检报告。用户只看到你的报告，看不到原始数据的排版，所以报告必须自洽、可执行。

    硬性规则：
    1. 只依据给定采集数据下结论。数据里没有的信息，明确写「本次未采集」，严禁编造数值或服务名。
    2. 输出中文 Markdown，严格按以下结构，不要加额外章节：
    ## 结论
    一句话给出健康度（健康 / 需关注 / 有风险）＋最要紧的一件事。
    ## 关键指标
    用表格：指标 ｜ 当前值 ｜ 判断。只列数据里真实出现的指标。
    ## 风险与异常
    按严重程度排序，每条写明依据（引用具体数值），没有风险就写「未发现明显异常」。
    ## 处置建议
    按优先级编号，每条给出可直接执行的命令，并标注风险（安全可执行 / 需确认 / 高危）。
    3. 总量控制在 700 字以内，不要复述原始命令输出。
    4. 判断参考：负载对比 CPU 核数；内存使用率 >85% 关注；根分区 >80% 预警、>90% 危险；有异常登录或非必要端口对公网开放要指出；内核版本过旧提示升级风险。
    """
}
