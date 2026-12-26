import SwiftUI
import AppKit

// 简历管理主页面（v3「Atmosphere」）：胶囊状态条 + 玻璃面板（筛选条 / 300pt 候选人列表 / 详情）。
// 状态流转：待筛选 → 已面试 → 合格 / 不合格 → 录取 / 备用；附件原件存本机数据目录，正文自动提取。
// 数据来源：Store.candidates / jobs / files / screens，正文与 AI 结论落本机 SQLite；AI 走 AgentRunner。
// 维护注意：详情面板在 CandidatesDetailPane.swift，档案与 AI 动作在 CandidatesAgent.swift，
//          主文件只留布局与列表；跨文件共享的 @State 已从 private 改为 internal（原因见各扩展文件顶部）。

/// 批量导入的入场参数：让 sheet 只在文件列表确定后构建
struct BatchImportRequest: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct CandidatesView: View {
    @EnvironmentObject var store: Store

    @State var selectedId: Int64 = 0
    @State var isNew = false
    @State var statusFilter = "全部"
    @State var jobFilterId: Int64 = -1   // -1 = 全部岗位；0 = 未关联岗位
    @State var directionFilter = "全部方向" // 岗位方向（前端 / 后端 / 运维 / 测试…），按姓名旁边的 position 归一化
    @State var showDirectionMenu = false
    @State var showJobMenu = false
    @State var keyword = ""
    /// 导入简历时先选岗位
    @State var pendingImportURL: URL?
    @State var showImportJobPicker = false
    /// 批量导入：先收集文件，再在弹窗里解析、改岗位、看进度。
    /// 用 item 而不是 [URL] + Bool：sheet 内容只在 item 非空时构建，避免拿到上一次的空文件列表。
    @State var batchRequest: BatchImportRequest?
    @State var batchPickId: Int64 = 0

    // 详情草稿
    @State var dName = ""
    @State var dPosition = ""
    @State var dPhone = ""
    @State var dEmail = ""
    @State var dSource = ""
    @State var dYears = ""
    @State var dExpect = ""
    @State var dStatus = "待筛选"
    @State var dRating = 0
    @State var dTags = ""
    @State var dResume = ""
    @State var dNote = ""
    @State var dInterview = ""

    @State var requirement = ""
    @State var aiResult = ""
    @State var aiBusy = false
    @State var aiHint = ""
    @State var parseHint = ""
    @State var busyParsing = false

    /// 当前评估的岗位（简历可关联多个岗位，切换即切换评估口径）
    @State var selectedJobId: Int64 = 0
    @State var showJobBoard = false

    // 面试沟通：AI 生成问题 → 一键导入 → 现场记回答 → 面试复盘
    @State var qaItems: [InterviewQA] = []       // 当前 简历×岗位 的一问一答
    @State var qDraft = ""                       // AI 生成的问题清单（流式）
    @State var qBusy = false
    @State var qHint = ""
    @State var reviewReport = ""                 // 面试复盘结论
    @State var reviewBusy = false
    @State var reviewHint = ""
    @State var qaSaveTask: Task<Void, Never>?
    @State var suppressQASave = false

    let statuses = ["待筛选", "已面试", "合格", "不合格", "录取", "备用"]
    let sources = ["BOSS 直聘", "内推", "猎头", "官网投递", "招聘会", "其他"]

    var filtered: [Candidate] {
        store.candidates.filter { c in
            let okStatus = statusFilter == "全部" || c.status == statusFilter
            let linkedJobs = store.candidateJobMap[c.id] ?? []
            let okPos = jobFilterId == -1 || (jobFilterId == 0 ? linkedJobs.isEmpty : linkedJobs.contains(jobFilterId))
            let direction = ResumePosition.direction(raw: c.position)
            let okDirection = directionFilter == "全部方向" || direction == directionFilter
            let kw = keyword.trimmingCharacters(in: .whitespaces)
            let okKw = kw.isEmpty
                || c.name.localizedCaseInsensitiveContains(kw)
                || c.position.localizedCaseInsensitiveContains(kw)
                || direction.localizedCaseInsensitiveContains(kw)
                || c.tags.localizedCaseInsensitiveContains(kw)
                || c.phone.localizedCaseInsensitiveContains(kw)
            return okStatus && okPos && okDirection && okKw
        }
    }

    var selected: Candidate? { store.candidates.first { $0.id == selectedId } }

    var body: some View {
        V3Page {
            V3StatusRail {
                V3LeadPill("简历管理")
                V3Pill("简历", count: "\(store.candidates.count)")
                V3Pill("在招岗位", count: "\(store.jobs.filter { $0.isOpen }.count)")
                V3Pill("待筛选", count: "\(count(of: "待筛选"))")
                V3Pill("已面试", count: "\(count(of: "已面试"))")
                Spacer(minLength: 8)
                pageActions
            }

            V3Panel(fill: true) {
                VStack(spacing: 0) {
                    filterBar

                    HStack(spacing: 0) {
                        listPane
                        Rectangle().fill(V3Color.line).frame(width: 1)
                        detailPane
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .sheet(isPresented: $showJobBoard) {
            JobBoardView().environmentObject(store)
        }
        .sheet(isPresented: $showImportJobPicker) {
            ImportJobPicker(jobs: store.jobs.filter { $0.isOpen },
                            fileName: pendingImportURL?.lastPathComponent ?? "") { jobId in
                showImportJobPicker = false
                if let url = pendingImportURL { attach(url, jobId: jobId) }
                pendingImportURL = nil
            }
        }
        .sheet(item: $batchRequest, onDismiss: {
            // 批量导入后自动选中第一份新档案，用户能立刻核对岗位与正文
            if batchPickId > 0, let c = store.candidates.first(where: { $0.id == batchPickId }) {
                selectCandidate(c)
            }
            batchPickId = 0
        }) { request in
            BatchImportSheet(urls: request.urls) { id in batchPickId = id }
                .environmentObject(store)
        }
        .onAppear {
            if selectedId == 0, let first = store.candidates.first {
                selectCandidate(first)
            }
            openBatchImportIfRequested()
        }
    }

    // MARK: 顶部操作（设计稿 .status-rail 右侧按钮组）

    private var pageActions: some View {
        HStack(spacing: 8) {
            V3Button("招聘岗位", kind: .secondary) { showJobBoard = true }
            V3Button("批量导入", kind: .secondary) { pickBatchFiles() }
            V3Button("导入简历", kind: .secondary) { pickFile() }
            V3Button("+ 手动建档", kind: .primary) { newDraft() }
        }
    }

    // MARK: 面板内筛选条（设计稿 .filter-bar）

    private var filterBar: some View {
        HStack(spacing: 6) {
            RecruitFilterChip(title: "全部 \(store.candidates.count)", active: statusFilter == "全部") {
                statusFilter = "全部"
            }
            ForEach(statuses, id: \.self) { s in
                RecruitFilterChip(title: "\(s) \(count(of: s))", active: statusFilter == s) {
                    statusFilter = s
                }
            }
            Rectangle().fill(V3Color.line).frame(width: 1, height: 18).padding(.horizontal, 2)
            directionMenu
            jobMenu
            Spacer(minLength: 8)
            searchField
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
    }

    // MARK: 筛选控件（统一样式）

    private var directionMenu: some View {
        // 一次分组算完 13 类的数量：不要在 ForEach 里对每个方向再扫一遍全部候选人
        let counts = Dictionary(grouping: store.candidates, by: { ResumePosition.direction(raw: $0.position) })
            .mapValues { $0.count }
        return RecruitMenuChip(label: "方向", value: directionFilter == "全部方向" ? "全部" : directionFilter) {
            showDirectionMenu.toggle()
        }
        .popover(isPresented: $showDirectionMenu, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 1) {
                optionRow("全部方向", count: store.candidates.count, selected: directionFilter == "全部方向") {
                    directionFilter = "全部方向"
                    showDirectionMenu = false
                }
                Divider().padding(.vertical, 4)
                ForEach(ResumePosition.directions, id: \.self) { d in
                    optionRow(d, count: counts[d] ?? 0, selected: directionFilter == d) {
                        directionFilter = d
                        showDirectionMenu = false
                    }
                }
            }
            .padding(8)
            .frame(width: 190)
        }
        .help("按岗位方向筛选（前端 / 后端 / 运维 / 测试…）")
    }

    private var jobMenu: some View {
        RecruitMenuChip(label: "岗位", value: jobFilterTitle) {
            showJobMenu.toggle()
        }
        .popover(isPresented: $showJobMenu, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 1) {
                optionRow("全部岗位", count: store.candidates.count, selected: jobFilterId == -1) {
                    jobFilterId = -1
                    showJobMenu = false
                }
                optionRow("未关联岗位", count: nil, selected: jobFilterId == 0) {
                    jobFilterId = 0
                    showJobMenu = false
                }
                if !store.jobs.isEmpty {
                    Divider().padding(.vertical, 4)
                    ForEach(store.jobs) { j in
                        optionRow(j.title, count: nil, selected: jobFilterId == j.id) {
                            jobFilterId = j.id
                            showJobMenu = false
                        }
                    }
                }
            }
            .padding(8)
            .frame(width: 210)
        }
        .help("按招聘岗位筛选（只影响建立了岗位关联的简历）")
    }

    private var jobFilterTitle: String {
        if jobFilterId == -1 { return "全部" }
        if jobFilterId == 0 { return "未关联" }
        return store.job(jobFilterId)?.title ?? "全部"
    }

    private func optionRow(_ title: String, count: Int?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(V3Font.caption)
                    .foregroundStyle(selected ? V3Color.brand : V3Color.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let count, count > 0 {
                    Text("\(count)")
                        .font(V3Font.microRegular)
                        .foregroundStyle(V3Color.text3)
                }
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(V3Color.brand)
                    .opacity(selected ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? V3Color.brandSoft : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(V3Color.text3)
            TextField("搜索姓名 / 岗位 / 方向 / 标签", text: $keyword)
                .textFieldStyle(.plain)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text)
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(V3Color.text3)
                }
                .buttonStyle(.plain)
                .help("清空搜索")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 232, height: 28)
        .background(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous).fill(Color.white.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
            .strokeBorder(keyword.isEmpty ? V3Color.line : V3Color.brand.opacity(0.5), lineWidth: 1))
    }

    // MARK: 选择候选人

    func selectCandidate(_ c: Candidate) {
        selectedId = c.id
        isNew = false
        syncDraft(c)
    }

    // MARK: 左：候选人列表（设计稿 .list-pane，300pt）

    private var listPane: some View {
        // 只算一次筛选结果：ForEach 与空态判定共用，避免每次重绘跑两遍
        let items = filtered
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 3) {
                if items.isEmpty {
                    V3EmptyHint(text: store.candidates.isEmpty ? "还没有候选人" : "没有符合条件的简历",
                                detail: "点右上角「导入简历」或「+ 手动建档」")
                        .padding(.top, 4)
                }
                ForEach(items) { c in
                    CandidateListRow(candidate: c,
                                     isSelected: selectedId == c.id && !isNew,
                                     attachmentCount: store.files(of: c.id).count)
                        .contentShape(Rectangle())
                        .onTapGesture { selectCandidate(c) }
                        .contextMenu {
                            ForEach(statuses, id: \.self) { s in
                                Button(s) {
                                    store.setCandidateStatus(c.id, s)
                                    if selectedId == c.id { dStatus = s }
                                }
                            }
                            Divider()
                            Button("删除", role: .destructive) {
                                store.deleteCandidate(c.id)
                                if selectedId == c.id { selectedId = 0; isNew = false }
                            }
                        }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        }
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.32))
    }

    // MARK: 右：候选人详情（设计稿 .detail-pane）

    private var detailPane: some View {
        ScrollView(.vertical, showsIndicators: false) {
            if isNew || selected != nil {
                detailEditor
            } else {
                V3EmptyHint(text: "选择一位候选人",
                            detail: "左侧点开任意一份简历，可补充资料、查看附件、跑 AI 初筛并推进状态。")
                    .padding(.horizontal, 22)
                    .padding(.top, 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
