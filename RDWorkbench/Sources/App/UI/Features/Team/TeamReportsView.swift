import SwiftUI

// 汇报与总结页（v3「Atmosphere」）：胶囊状态条 + 玻璃面板（类型筛选条 / 340pt 报告列表 / 正文阅读）。
// 数据来源：Store.reports（本机 SQLite）、GitInsight.dailyDigest（关联仓库提交 + 任务变化）、AgentRunner。
// 维护注意：左侧列表和右侧正文放在同一个玻璃面板的两栏里，选中态由 selected 绑定；
//          生成过程是异步流式，期间要禁用按钮，避免连点导致重复落库。新增与编辑共用 ReportForm。

// MARK: - 汇报与总结

struct ReportsView: View {
    @EnvironmentObject var store: Store
    @State private var kind = "全部"
    @State private var selected: ReportItem?
    @State private var draft = ReportItem()
    @State private var showForm = false
    private let kinds = ["晨报", "日报", "周报", "月报", "工作总结"]
    @State private var aiBusy = false
    @State private var aiHint = ""

    private var filtered: [ReportItem] {
        kind == "全部" ? store.reports : store.reports.filter { $0.kind == kind }
    }

    /// 本周（周一为一周之始）的汇报数量。
    private var weekCount: Int {
        var cal = Calendar.current
        cal.firstWeekday = 2
        guard let interval = cal.dateInterval(of: .weekOfYear, for: Date()) else { return 0 }
        return store.reports.filter { r in
            guard let d = DateUtil.parse(r.reportDate) else { return false }
            return d >= interval.start && d < interval.end
        }.count
    }

    var body: some View {
        V3Page {
            V3StatusRail {
                V3LeadPill("汇报与总结")
                V3Pill("报告", count: "\(store.reports.count)")
                V3Pill("本周", count: "\(weekCount)")
                Spacer(minLength: 8)
                V3Button(aiBusy ? "收集中…" : "今日研发日报", kind: .secondary) {
                    Task { await generateDailyReport() }
                }
                .disabled(aiBusy)
                V3Button(aiBusy ? "生成中…" : "✦ AI 汇总", kind: .secondary) {
                    Task { await summarize() }
                }
                .disabled(aiBusy)
                V3Button("+ 新增", kind: .primary) {
                    draft = ReportItem(reportDate: DateUtil.today())
                    showForm = true
                }
            }

            V3Panel(fill: true) {
                VStack(spacing: 0) {
                    filterBar
                    HStack(spacing: 0) {
                        reportList
                        Rectangle().fill(V3Color.line).frame(width: 1)
                        reportBody
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .sheet(isPresented: $showForm) {
            ReportForm(item: $draft) { saved in
                store.saveReport(saved)
                selected = store.reports.first { $0.id == saved.id } ?? saved
                showForm = false
            } onCancel: {
                showForm = false
            }
            .environmentObject(store)
        }
        .onAppear { ensureSelection() }
        .onChange(of: kind) { _, _ in ensureSelection() }
        .onChange(of: store.reports) { _, _ in ensureSelection() }
    }

    /// 选中项不在当前筛选 / 已删除时，自动落到当前列表第一条（设计稿默认选中态）。
    private func ensureSelection() {
        let list = filtered
        if let s = selected, let fresh = list.first(where: { $0.id == s.id }) {
            selected = fresh
            return
        }
        selected = list.first
    }

    private func focusNewest() {
        guard let first = store.reports.first else { return }
        if kind != "全部", first.kind != kind { kind = "全部" }
        selected = first
    }

    // MARK: 面板内筛选条

    private var filterBar: some View {
        HStack(spacing: 6) {
            TeamFilterChip(title: "全部", active: kind == "全部") { kind = "全部" }
            ForEach(kinds, id: \.self) { k in
                TeamFilterChip(title: k, active: kind == k) { kind = k }
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
        .overlay(alignment: .trailing) {
            if !aiHint.isEmpty {
                Text(aiHint)
                    .font(V3Font.microRegular)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.trailing, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 620, alignment: .trailing)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: 左：报告列表（设计稿 .list-pane，340pt）

    private var reportList: some View {
        let items = filtered
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 3) {
                if items.isEmpty {
                    V3EmptyHint(text: "暂无汇报",
                                detail: "点右上角「+ 新增」写一篇，或用「今日研发日报」自动生成")
                        .padding(.top, 4)
                }
                ForEach(items) { r in
                    ReportListRow(report: r, isSelected: selected?.id == r.id) {
                        selected = r
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        }
        .frame(width: 340)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.32))
    }

    // MARK: 右：报告正文（设计稿 .report-body）

    @ViewBuilder
    private var reportBody: some View {
        if let r = selected {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(displayTitle(r))
                            .font(V3Font.h2)
                            .foregroundStyle(V3Color.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        V3Button("编辑", kind: .mini) {
                            draft = r
                            showForm = true
                        }
                        .help("编辑这条汇报")
                        Button(role: .destructive) {
                            store.deleteReport(r.id)
                            selected = nil
                            ensureSelection()
                        } label: {
                            Text("删除")
                                .font(V3Font.caption)
                                .foregroundStyle(V3Color.danger)
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background(Color.white.opacity(0.80), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(V3Color.line, lineWidth: 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .help("删除这条汇报")
                    }
                    Text(byline(r))
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .padding(.top, 6)
                    Rectangle().fill(V3Color.line).frame(height: 1).padding(.top, 14)
                    MarkdownView(text: r.content.isEmpty ? "无内容" : r.content, size: 13)
                        .padding(.top, 14)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading) {
                V3EmptyHint(text: "选择一条汇报", detail: "左侧列表里点开任意一条，正文会显示在这里。")
                Spacer(minLength: 0)
            }
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func displayTitle(_ r: ReportItem) -> String {
        if !r.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return r.title }
        let k = r.kind.isEmpty ? "汇报" : r.kind
        let d = TeamDateText.short(r.reportDate, withTime: false)
        return d.isEmpty ? k : "\(k) · \(d)"
    }

    private func byline(_ r: ReportItem) -> String {
        var parts: [String] = []
        if !r.kind.isEmpty { parts.append(r.kind) }
        let member = store.members.first { $0.id == r.memberId }?.name
        parts.append(member ?? "未指派")
        if !r.reportDate.isEmpty { parts.append(r.reportDate) }
        return parts.joined(separator: " · ")
    }

    /// 一键研发日报：汇集关联仓库提交 + 任务变化 → AI 整理 → 存为日报
    private func generateDailyReport() async {
        aiBusy = true
        aiHint = "正在汇集仓库提交与任务动态…"
        if store.projects.allSatisfy({ $0.repoIdList.isEmpty }) {
            aiHint = "还没有项目关联仓库：到「项目管理」编辑项目，勾选关联仓库后就能自动带出提交"
            aiBusy = false
            return
        }
        let digest = await GitInsight.dailyDigest(store: store, online: true)
        if digest.isEmpty {
            aiHint = "今天关联仓库没有提交、任务也没有状态变化，暂无可写内容"
            aiBusy = false
            return
        }
        aiHint = "正在生成日报…"
        do {
            let system = """
            你是研发团队的管理助理，根据给定素材生成一份简洁的今日研发日报（Markdown）。
            输出结构：
            1. 「今日概览」：2-3 句话总结今天研发的整体进展
            2. 「代码提交」：按仓库 / 作者归类列出要点，材料里没有的仓库写「今日无提交」
            3. 「任务进展」：今天状态变化的任务、进行中的任务；并给出建议——例如已有提交但状态还是待办/进行中的，建议调整为待评审或已完成，说明理由
            4. 「风险与跟进」：逾期任务、7 天内到期、需要协调的事项
            规则：只基于材料，不编造；材料未体现的写「今日无」；中文输出。
            """
            let result = try await AIClient.chat(system: system, user: digest.material)
            // 留痕：日报也是 AI 产出，ai_runs 里要能查到（以前这条路径完全不记录，排查时像凭空生成）
            AgentRunner.record(slug: "report-daily", store: store,
                               input: String(digest.material.prefix(400)),
                               output: String(result.content.prefix(4000)),
                               tokens: result.totalTokens, duration: result.duration,
                               model: result.model, name: "研发日报")
            store.saveReport(ReportItem(kind: "日报", title: "研发日报·\(DateUtil.today())",
                                        content: result.content, reportDate: DateUtil.today()))
            focusNewest()
            let commitCount = digest.groups.reduce(0) { $0 + $1.commits.count }
            aiHint = "✅ 已生成研发日报（\(digest.groups.count) 个仓库 \(commitCount) 条提交 · \(digest.statusChanged.count) 项任务变动）"
        } catch {
            _ = AgentRunner.recordFailure(slug: "report-daily", store: store,
                                          input: String(digest.material.prefix(400)),
                                          error: error, duration: 0,
                                          model: AIClient.loadConfig().model, name: "研发日报")
            aiHint = "生成失败：\(error.localizedDescription)"
        }
        aiBusy = false
    }

    /// 调用「工作总结」Agent：汇总任务 + 已有汇报，生成一篇总结并存入库
    private func summarize() async {
        aiBusy = true
        aiHint = "正在调用工作总结 Agent…"
        var parts: [String] = []
        if !store.tasks.isEmpty { parts.append("## 任务列表\n" + AIContext.tasks(store.tasks)) }
        if !store.projects.isEmpty { parts.append("## 项目进度\n" + AIContext.projects(store.projects)) }
        if !store.reports.isEmpty { parts.append("## 已有汇报\n" + AIContext.reports(store.reports.prefix(15).map { $0 }, store: store)) }
        do {
            let outcome = try await AgentRunner.streamInto(slug: "weekly-summary",
                                                           context: parts.joined(separator: "\n\n"),
                                                           input: "周期：\(DateUtil.today()) 前后一周", store: store,
                                                           onText: { _ in })
            store.saveReport(ReportItem(kind: "工作总结", title: "AI 汇总·\(DateUtil.today())",
                                        content: outcome.content, reportDate: DateUtil.today()))
            focusNewest()
            aiHint = "已生成并保存（\(String(format: "%.1f", outcome.duration))s" +
                     (outcome.tokens > 0 ? " · \(outcome.tokens) tokens" : "") + "）"
            aiBusy = false
        } catch {
            aiHint = "运行失败：\(error.localizedDescription)"; aiBusy = false
        }
    }
}

// MARK: - 左侧报告行（设计稿 .report-item）

private struct ReportListRow: View {
    let report: ReportItem
    let isSelected: Bool
    let action: () -> Void

    @State private var hovering = false

    private var titleText: String {
        if !report.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return report.title }
        let k = report.kind.isEmpty ? "汇报" : report.kind
        let d = TeamDateText.short(report.reportDate, withTime: false)
        return d.isEmpty ? k : "\(k) · \(d)"
    }

    private var isAI: Bool {
        report.title.hasPrefix("AI") || report.title.contains("AI 汇总")
    }

    private var excerpt: String {
        var s = report.content
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "> ", with: "")
            .replacingOccurrences(of: "- ", with: "")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "无内容" : s
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(titleText)
                        .font(V3Font.labelStrong)
                        .foregroundStyle(V3Color.text)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if isAI {
                        V3Tag("AI", tone: .neutral)
                    }
                    Text(TeamDateText.short(report.reportDate, withTime: false))
                        .font(V3Font.num(10, .regular))
                        .foregroundStyle(V3Color.text3)
                        .fixedSize()
                }
                Text(excerpt)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(2)
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .fill(isSelected ? V3Color.brand.opacity(0.05) : V3Color.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .strokeBorder(isSelected || hovering ? V3Color.brand : V3Color.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - 新增 / 编辑汇报

struct ReportForm: View {
    @Binding var item: ReportItem
    let onSave: (ReportItem) -> Void
    let onCancel: () -> Void
    @EnvironmentObject var store: Store

    @State private var kind = "日报"
    @State private var title = ""
    @State private var content = ""
    @State private var date = ""
    @State private var memberId: Int64 = 0
    private let kinds = ["晨报", "日报", "周报", "月报", "工作总结"]

    var body: some View {
        VStack(spacing: 0) {
            Text(item.id > 0 ? "编辑汇报" : "新增汇报")
                .font(DSFont.h3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                FormRow("类型") { Picker("", selection: $kind) { ForEach(kinds, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented) }
                FormRow("汇报人") {
                    Picker("", selection: $memberId) {
                        Text("未指派").tag(Int64(0))
                        ForEach(store.members) { Text($0.name).tag($0.id) }
                    }.pickerStyle(.menu).labelsHidden()
                }
                FormRow("日期") { WBDateField(text: $date, mode: .date, placeholder: "选择日期") }
                FormRow("标题") { TextField("如：研发日报 · 12-18（留空则按类型与日期显示）", text: $title).wbTextField() }
                FormRowVertical("内容") {
                    TextEditor(text: $content).font(.system(size: 13)).frame(minHeight: 320)
                        .dsTextArea()
                }
            }
            .padding(20)
            Divider()
            HStack {
                Button("取消") { onCancel() }.buttonStyle(.dsSecondary).keyboardShortcut(.cancelAction)
                Spacer()
                Button("保存") {
                    var r = item
                    r.kind = kind; r.memberId = memberId; r.reportDate = date.isEmpty ? DateUtil.today() : date
                    r.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    r.content = content
                    onSave(r); onCancel()
                }
                .buttonStyle(.dsPrimary)
            }
            .padding(20)
        }
        .frame(minWidth: 780, minHeight: 640)
        .background(DSColor.surface)
        .onAppear {
            kind = item.kind.isEmpty ? "日报" : item.kind
            title = item.title; content = item.content
            date = item.reportDate.isEmpty ? DateUtil.today() : item.reportDate
            memberId = item.memberId
        }
    }
}
