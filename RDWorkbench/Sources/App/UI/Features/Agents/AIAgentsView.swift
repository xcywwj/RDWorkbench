// Agent 配置页（v3「Atmosphere」语言，无设计稿页统一新做）：
//   status-rail（lead「AI Agents」+ 数据胶囊 + 页签 + 服务配置/运行历史）
//   + 左侧 Agent 列表面板（办公/邮件分段 + 新建）
//   + 右侧面板（上下文组装 + 流式运行结果）。
// 页签还挂「人设与记忆」「技能库」（这两个子页沿用原有 Steward*View，只套 v3 胶囊条外壳）。
//
// 分层：UI/Features/Agents 的页面装配层，职责止于「选数据源、拼上下文、展示输出」；
// 真正的模型调用在 Service/AI/AgentRunner.swift，编辑器与服务配置是独立 sheet。
// 维护注意：运行区是流式刷新 @State，别在这里加长耗时同步逻辑；
// 三个 sheet（编辑器 / 服务配置 / 运行历史）各有独立文件，改文案时别串页。

import SwiftUI

struct AIAgentsView: View {
    @EnvironmentObject var store: Store
    @State private var selectedId: Int64 = 0
    @State private var context = ""
    @State private var extra = ""
    @State private var output = ""
    @State private var thinking = ""
    @State private var running = false
    @State private var statusLine = ""
    @State private var renderMD = true
    @State private var runTask: Task<Void, Never>?
    @State private var showEditor = false
    @State private var editing = AgentItem()
    @State private var showConfig = false
    @State private var showHistory = false
    @State private var ctxSources: Set<String> = ["tasks"]
    @State private var selectedRepoId: Int64 = 0
    @State private var selectedBranch = ""
    @State private var module = "office"
    // 页签默认落在「Agent 配置」；--open-persona 直接到人设与记忆。
    @State private var tab = CommandLine.arguments.contains("--open-persona") ? 1 : 0

    private static let modules: [(String, String, String)] = [
        ("office", "办公", "briefcase"),
        ("mail", "邮件", "envelope")
    ]

    /// 已并入技能库的不再出现在这里（记录保留，只是不再是「一个 Agent」）
    private var visibleAgents: [AgentItem] {
        // 巡检方向已下线，运维类 agent 不再出现在列表（数据保留）
        store.agents.filter { $0.migrated == 0 && $0.module != "ops" }
    }

    private func visibleAgents(in m: String) -> [AgentItem] { visibleAgents.filter { $0.module == m } }

    private var moduleAgents: [AgentItem] { visibleAgents(in: module) }

    private var enabledCount: Int { visibleAgents.filter { $0.enabled == 1 }.count }

    /// 本模块里已迁走的数量
    private var migratedInModule: Int {
        store.agents.filter { $0.module == module && $0.migrated == 1 }.count
    }

    private var moduleTitle: String {
        Self.modules.first { $0.0 == module }?.1 ?? "办公"
    }

    /// 非办公模块的运行位置说明
    private var runHint: String? {
        switch module {
        case "mail": return "邮件 Agent 在「邮件中心」里运行：那里能读到真实邮件与账号上下文。这里负责配置（角色、模型、提示词）。"
        case "ops": return "运维 Agent 在「运维中心 → AI 运维」里运行：选一台服务器后点卡片，AI 自己登录采集再出报告。这里负责配置（角色、模型、采集命令）。"
        default: return nil
        }
    }

    private let sources: [(String, String)] = [
        ("projects", "项目进度"), ("tasks", "任务列表"), ("members", "成员状态"),
        ("events", "日程安排"), ("reports", "汇报记录"), ("commits", "Git 提交")
    ]

    private var selected: AgentItem? { store.agents.first { $0.id == selectedId } }

    private var availableBranches: [String] {
        store.cacheKinds(repoId: selectedRepoId).filter { $0.hasPrefix("commits:") }.map { String($0.dropFirst(8)) }
    }

    // MARK: - 页面骨架

    var body: some View {
        Group {
            if tab == 0 {
                agentPage
            } else {
                personaOrSkillsPage
            }
        }
    }

    private var tabControl: some View {
        V3SegmentedControl(options: [0, 1, 2], selection: $tab) { idx in
            switch idx {
            case 0: return "Agent 配置"
            case 1: return "人设与记忆"
            default: return "技能库"
            }
        }
    }

    private var agentPage: some View {
        V3Page(scroll: false) {
            V3StatusRail {
                V3LeadPill("AI Agents")
                V3Pill("已启用", count: "\(enabledCount)/\(visibleAgents.count)")
                V3Pill("技能", count: "\(store.stewardSkills.count)")
                V3Pill("运行记录", count: "\(store.aiRuns.count)")
                Spacer(minLength: 8)
                tabControl
                V3Button("服务配置", systemName: "gearshape", kind: .secondary) { showConfig = true }
                    .help("AI 服务配置")
                V3Button("运行历史", systemName: "clock.arrow.circlepath", kind: .secondary) { showHistory = true }
                    .help("查看运行历史（\(store.aiRuns.count)）")
            }

            HStack(alignment: .top, spacing: V3Metric.gap) {
                agentListPanel
                    .frame(width: 320)
                agentDetailPanel
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .sheet(isPresented: $showEditor) {
            AgentEditor(item: $editing) { saved in store.saveAgent(saved) } onCancel: { showEditor = false }
        }
        .sheet(isPresented: $showConfig) { AIServiceConfig() }
        .sheet(isPresented: $showHistory) { AIRunHistory().environmentObject(store) }
        .onAppear {
            if !moduleAgents.contains(where: { $0.id == selectedId }), let first = moduleAgents.first {
                select(first)
            }
            if selectedRepoId == 0 { selectedRepoId = store.repos.first?.id ?? 0 }
        }
        .onReceive(store.objectWillChange) { _ in
            if !moduleAgents.contains(where: { $0.id == selectedId }) {
                selectedId = moduleAgents.first?.id ?? 0
            }
        }
    }

    /// 人设与记忆 / 技能库：沿用原有整页视图（各自带 24/22 padding），顶上只加 v3 胶囊条。
    private var personaOrSkillsPage: some View {
        VStack(spacing: 0) {
            V3StatusRail {
                V3LeadPill("AI Agents")
                Spacer(minLength: 8)
                tabControl
            }
            .padding(.horizontal, V3Metric.pagePadH)
            .padding(.top, V3Metric.pagePadTop)
            .padding(.bottom, 4)

            Group {
                if tab == 1 {
                    StewardPersonaView().environmentObject(store)
                } else {
                    StewardSkillsView().environmentObject(store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 左侧列表面板

    private var agentListPanel: some View {
        V3Panel(padding: 0, fill: true) {
            VStack(alignment: .leading, spacing: 0) {
                V3PanelHeader("Agents", subtitle: "\(moduleAgents.count)") {
                    V3SegmentedControl(options: Self.modules.map(\.0), selection: $module) { id in
                        Self.modules.first { $0.0 == id }?.1 ?? id
                    }
                    .onChange(of: module) { _ in
                        if let first = moduleAgents.first { select(first) } else { selectedId = 0 }
                    }
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        if moduleAgents.isEmpty {
                            V3EmptyHint(text: migratedInModule == 0
                                        ? "「\(moduleTitle)」下还没有 Agent"
                                        : "「\(moduleTitle)」的 \(migratedInModule) 个 Agent 已并入技能库",
                                        detail: migratedInModule == 0 ? "点下方按钮新建一个" : nil)
                            if migratedInModule > 0 {
                                V3Button("去技能库", kind: .secondary) { tab = 2 }
                                    .padding(.top, 4)
                            }
                        }
                        ForEach(moduleAgents) { a in
                            agentListRow(a)
                        }
                        if migratedInModule > 0 && !moduleAgents.isEmpty {
                            Text("另有 \(migratedInModule) 个已并入技能库")
                                .font(V3Font.microRegular)
                                .foregroundStyle(V3Color.text3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 8)
                        }
                    }
                    .padding(12)
                }
                .frame(maxHeight: .infinity)

                Rectangle().fill(V3Color.line).frame(height: 1)

                HStack(spacing: 0) {
                    V3Button("在「\(moduleTitle)」新建 Agent", systemName: "plus", kind: .primary) {
                        var fresh = AgentItem(template: module == "ops" ? "" : "{{context}}\n\n{{input}}")
                        fresh.module = module
                        fresh.category = module == "ops" ? "运维巡检" : ""
                        editing = fresh
                        showEditor = true
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
            }
        }
    }

    private func agentListRow(_ a: AgentItem) -> some View {
        let on = a.enabled == 1
        let sel = selectedId == a.id
        return HStack(spacing: 10) {
            Image(systemName: a.icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(on ? V3Color.brand : V3Color.text3)
                .frame(width: 32, height: 32)
                .background(on ? V3Color.brandSoft : V3Color.neutralBg,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name)
                    .font(V3Font.bodyStrong)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Text(a.model.isEmpty ? a.category : "\(a.category) · \(a.model)")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            V3SetSwitch(isOn: Binding(get: { a.enabled == 1 }, set: { on in store.setAgentEnabled(a.id, on) }))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                .fill(sel ? V3Color.brandSoft : V3Color.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                .strokeBorder(sel ? V3Color.brandLine : V3Color.line, lineWidth: 1)
        )
        .shadow(color: sel ? .clear : V3Color.shadowTask, radius: 4, x: 0, y: 2)
        .contentShape(Rectangle())
        .onTapGesture { select(a) }
        .contextMenu {
            Button("编辑") { editing = a; showEditor = true }
            Button(a.enabled == 1 ? "停用" : "启用") { store.setAgentEnabled(a.id, a.enabled != 1) }
            if a.builtin == 0 {
                Button("删除", role: .destructive) { store.deleteAgent(a.id) }
            }
        }
    }

    // MARK: - 右侧详情面板

    @ViewBuilder
    private var agentDetailPanel: some View {
        if let a = selected {
            V3Panel(padding: 0, fill: true) {
                VStack(alignment: .leading, spacing: 0) {
                    agentHeader(a)
                    Rectangle().fill(V3Color.line).frame(height: 1)
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 16) {
                            if a.enabled != 1 {
                                HStack(spacing: 5) {
                                    Image(systemName: "pause.circle.fill").font(.system(size: 11))
                                    Text("该 Agent 已停用，打开左侧开关后才能运行").font(V3Font.caption)
                                }
                                .foregroundStyle(V3Color.warning)
                            }
                            if let hint = runHint {
                                HStack(alignment: .top, spacing: 7) {
                                    Image(systemName: "info.circle").font(.system(size: 11)).padding(.top, 1)
                                    Text(hint).font(V3Font.caption).fixedSize(horizontal: false, vertical: true)
                                }
                                .foregroundStyle(V3Color.info)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(V3Color.infoBg, in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
                            }

                            if a.module == "ops" {
                                opsCommandSection(a)
                            } else {
                                contextSection
                            }

                            Rectangle().fill(V3Color.line).frame(height: 1)

                            VStack(alignment: .leading, spacing: 8) {
                                sectionTitle("补充指令")
                                TextField("例如：重点看性能问题 / 只输出行动项", text: $extra).wbTextField()
                            }

                            if !statusLine.isEmpty {
                                Text(statusLine)
                                    .font(V3Font.caption)
                                    .foregroundStyle(V3Color.text3)
                            }

                            Rectangle().fill(V3Color.line).frame(height: 1)

                            resultSection
                        }
                        .padding(18)
                    }
                }
            }
        } else {
            V3Panel(padding: 0, fill: true) {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    V3EmptyHint(text: "选择一个 Agent",
                                detail: "左侧点开任意一个 Agent，配置上下文后即可运行。")
                        .padding(.horizontal, 40)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func agentHeader(_ a: AgentItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: a.icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(a.enabled == 1 ? V3Color.brand : V3Color.text3)
                .frame(width: 42, height: 42)
                .background(a.enabled == 1 ? V3Color.brandSoft : V3Color.neutralBg,
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(a.name)
                        .font(V3Font.h2)
                        .foregroundStyle(V3Color.text)
                        .lineLimit(1)
                    V3Tag(a.enabled == 1 ? "已启用" : "已停用", tone: a.enabled == 1 ? .done : .neutral)
                    V3Tag(moduleTitle, tone: .neutral)
                    if !a.model.isEmpty {
                        V3Tag(a.model, tone: .brand)
                    }
                }
                Text("角色设定：\(String(a.prompt.prefix(60)).replacingOccurrences(of: "\n", with: " "))…")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                V3Button("编辑", kind: .secondary) { editing = a; showEditor = true }
                if a.module == "office" {
                    V3Button(running ? "运行中…" : "运行",
                             systemName: running ? "hourglass" : "play.fill",
                             kind: .primary) {
                        runTask?.cancel()
                        runTask = Task { await run() }
                    }
                    .disabled(running || a.enabled != 1)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    private func sectionTitle(_ title: String, caption: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(V3Font.h3)
                .foregroundStyle(V3Color.text)
            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 上下文来源

    private var contextSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("上下文来源", caption: "已选 \(ctxSources.count) 项")
            FlowRow(items: sources.map { ($0.1, $0.0) }, selected: $ctxSources)

            if ctxSources.contains("commits") && !store.repos.isEmpty {
                HStack(spacing: 10) {
                    Picker("仓库", selection: $selectedRepoId) {
                        ForEach(store.repos) { Text($0.name).tag($0.id) }
                    }.pickerStyle(.menu).frame(width: 200)
                    Picker("分支", selection: $selectedBranch) {
                        ForEach(availableBranches, id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.menu).frame(width: 150)
                    Spacer(minLength: 0)
                }
            }

            HStack {
                V3Button("自动收集上下文", kind: .secondary) { collectContext() }
                Spacer()
                Text("\(context.count) 字")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
            }
            TextEditor(text: $context)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(V3Color.text)
                .scrollContentBackground(.hidden)
                .frame(height: 120)
                .padding(8)
                .background(V3Color.surfaceAlt)
                .clipShape(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .stroke(V3Color.line, lineWidth: 1)
                )
            Text("上下文可手工修改，运行前的内容才是模型实际看到的")
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
        }
    }

    /// 运维 Agent：只读展示采集命令（改命令走编辑器）
    private func opsCommandSection(_ a: AgentItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("采集命令", caption: a.commandList.isEmpty ? "不连服务器（本地动作）" : "\(a.commandList.count) 条")
            if a.commandList.isEmpty {
                Text("这个 Agent 没有采集命令，在运维中心点它只会打开本机操作记录。")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(a.commandList.enumerated()), id: \.offset) { _, cmd in
                        Text(cmd)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(V3Color.text2)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(V3Color.surfaceAlt)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
            Text("点右上角「编辑」可以改命令、改分析提示词，保存后立即对运维中心生效。")
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
        }
    }

    // MARK: - 运行结果

    private var resultSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("运行结果")
                    .font(V3Font.h3)
                    .foregroundStyle(V3Color.text)
                Spacer(minLength: 8)
                V3SegmentedControl(options: [true, false], selection: $renderMD) { $0 ? "Markdown" : "纯文本" }
                if running {
                    Text(output.isEmpty ? (thinking.isEmpty ? "连接中…" : "思考中…") : "输出中…")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                    V3Button("停止", kind: .secondary) { runTask?.cancel() }
                }
            }

            if output.isEmpty && running {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.6)
                    Text(thinking.isEmpty ? "模型加载中…" : "推理过程中，正式输出随后开始")
                        .font(V3Font.caption).foregroundStyle(V3Color.text3)
                }
                if !thinking.isEmpty {
                    Text(thinking.count > 120 ? String(thinking.suffix(120)) + "…" : thinking)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(3)
                }
            } else if output.isEmpty && !running {
                V3EmptyHint(text: "点击右上角「运行」，结果会实时流式输出在这里")
            } else if !output.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if renderMD {
                                MarkdownView(text: output)
                            } else {
                                Text(output)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(V3Color.text2)
                                    .lineSpacing(3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Color.clear.frame(height: 1).id("md-end")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 320)
                    .padding(12)
                    .background(V3Color.surfaceAlt)
                    .clipShape(RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                            .stroke(V3Color.line, lineWidth: 1)
                    )
                    .onChange(of: output) { _ in
                        proxy.scrollTo("md-end", anchor: .bottom)
                    }
                }
                HStack(spacing: 8) {
                    V3Button("复制原文", kind: .secondary) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(output, forType: .string)
                    }
                    V3Button("存为工作总结", kind: .secondary) { save(asReport: true) }
                    V3Button("存为会议纪要", kind: .secondary) { save(asReport: false) }
                    Spacer(minLength: 0)
                    Text("\(output.count) 字")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                }
            }
        }
    }

    // MARK: - 选择 / 上下文 / 运行

    private func select(_ a: AgentItem) {
        selectedId = a.id
        context = ""; output = ""; statusLine = ""
        thinking = ""
        extra = ""
        runTask?.cancel()
        runTask = nil
    }

    private func collectContext() {
        var parts: [String] = []
        if ctxSources.contains("projects") && !store.projects.isEmpty {
            parts.append("## 项目进度\n" + AIContext.projects(store.projects))
        }
        if ctxSources.contains("tasks") && !store.tasks.isEmpty {
            parts.append("## 任务列表\n" + AIContext.tasks(store.tasks))
        }
        if ctxSources.contains("members") && !store.members.isEmpty {
            parts.append("## 成员状态\n" + AIContext.members(store.members))
        }
        if ctxSources.contains("events") && !store.events.isEmpty {
            parts.append("## 日程安排\n" + AIContext.events(store.events))
        }
        if ctxSources.contains("reports") && !store.reports.isEmpty {
            parts.append("## 汇报记录\n" + AIContext.reports(store.reports, store: store))
        }
        if ctxSources.contains("commits"), let repo = store.repos.first(where: { $0.id == selectedRepoId }), selectedBranch.isEmpty == false,
           let raw = store.cacheGet(repoId: repo.id, kind: "commits:" + selectedBranch) {
            let cs = decodeCommits(raw)
            parts.append("## Git 提交\n" + AIContext.commits(cs, repo: "\(repo.owner)/\(repo.repoName)", branch: selectedBranch))
        }
        context = parts.isEmpty ? "（没有选中数据源，或对应数据为空）" : parts.joined(separator: "\n\n")
    }

    private func decodeCommits(_ s: String) -> [GitCommit] {
        guard let data = s.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return arr.compactMap { c in
            guard let sha = c["sha"] as? String else { return nil }
            return GitCommit(sha: sha, message: c["message"] as? String ?? "", author: c["author"] as? String ?? "-",
                             date: c["date"] as? String ?? "", htmlUrl: c["html_url"] as? String ?? "")
        }
    }

    /// 流式运行：边收边渲染，推理模型的思考阶段单独提示
    private func run() async {
        guard let a = selected else { return }
        output = ""
        thinking = ""
        running = true
        statusLine = "正在调用 \(a.model.isEmpty ? "默认模型" : a.model)…"
        let started = Date()
        var thinkChars = 0
        do {
            let outcome = try await AgentRunner.streamInto(
                slug: a.slug, context: context, input: extra, store: store,
                onThinking: { t in
                    thinkChars += t.count
                    thinking += t
                },
                onText: { partial in output = partial }
            )
            statusLine = outcome.content.isEmpty
                ? "模型没有产出正文（思考 \(thinkChars) 字后结束），可调大服务配置里的 max_tokens 重试"
                : "完成 · 耗时 \(String(format: "%.1f", outcome.duration))s" +
                  (outcome.tokens > 0 ? " · tokens \(outcome.tokens)" : "") +
                  (thinkChars > 0 ? " · 思考 \(thinkChars) 字" : "")
            thinking = ""
            running = false
        } catch {
            output = ""
            statusLine = "运行失败：\(error.localizedDescription)"
            thinking = ""
            running = false
        }
        _ = started
    }

    private func save(asReport: Bool) {
        guard let a = selected, !output.isEmpty else { return }
        if asReport {
            store.saveReport(ReportItem(kind: "工作总结", title: "\(a.name)·\(DateUtil.today())",
                                        content: output, reportDate: DateUtil.today()))
        } else {
            store.saveMeeting(MeetingItem(title: "\(a.name)·\(DateUtil.today())",
                                          meetDate: DateUtil.today(), attendees: "", minutes: output))
        }
        statusLine = asReport ? "已保存到「汇报与总结」" : "已保存到「会议纪要」"
    }
}

// MARK: - 上下文来源多选芯片（v3：选中 = 品牌浅底 + 品牌描边）

struct FlowRow: View {
    let items: [(String, String)]
    @Binding var selected: Set<String>

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: 120), spacing: 8)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(items, id: \.1) { item in
                let on = selected.contains(item.1)
                Button {
                    if on { selected.remove(item.1) } else { selected.insert(item.1) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 11))
                            .foregroundStyle(on ? V3Color.brand : V3Color.text3)
                        Text(item.0)
                            .font(V3Font.caption)
                            .foregroundStyle(on ? V3Color.brand : V3Color.text2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                            .fill(on ? V3Color.brandSoft : V3Color.surfaceAlt)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                            .strokeBorder(on ? V3Color.brandLine : V3Color.line, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
