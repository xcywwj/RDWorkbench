import SwiftUI

// 员工沟通（1on1）：v3「Atmosphere」版式 —— 胶囊状态条 + 玻璃面板（左 280 谈话列表 / 右详情编辑）。
// 数据来源：Store.talks（本机 SQLite）；录音转写用 SpeechTranscriber，AI 方案 / 复盘走 AgentRunner。
// 维护注意：详情编辑在 TalksDetailEditor.swift，动作与 AI 在 TalksCoach.swift，本文件只留列表与骨架；
//          切换记录前会先自动保存草稿（commitDraftIfDirty），这段兜底别删，否则 AI 生成结果会丢。

struct TalksView: View {
    @EnvironmentObject var store: Store
    @StateObject var transcriber = SpeechTranscriber()

    @State var selectedId: Int64 = 0
    @State var isNew = false
    @State var showNewSheet = false
    @State var memberFilter: Int64 = -1
    @State var categoryFilter = "全部"

    @State var draftMemberId: Int64 = 0
    @State var draftDate = ""
    @State var draftPlace = ""
    @State var draftCategory = "工作状态"
    @State var draftMood = "平稳"
    @State var draftParticipants = ""
    @State var draftSummary = ""
    @State var draftAdvice = ""
    @State var adviceEditing = false   // 后续建议：默认渲染 Markdown，点「编辑」才进纯文本
    @State var summaryEditing = false  // 谈话摘要：已有内容按 Markdown 渲染，点「编辑」才进纯文本

    // 沟通前准备 → 现场对照 → 谈完复盘
    @State var draftGoal = ""          // 这次为什么谈
    @State var draftPlan = ""          // AI 沟通方案
    @State var draftPoints: [TalkPoint] = []   // 沟通点清单（可勾选）
    @State var draftResult = ""        // AI 复盘结论
    @State var draftStatus = "已沟通"   // 待沟通 / 已沟通
    @State var planBusy = false
    @State var planHint = ""
    @State var reviewBusy = false
    @State var reviewHint = ""

    @State var aiBusy = false
    @State var aiHint = ""

    let categories = ["工作状态", "心理状态", "绩效反馈", "职业发展", "冲突协调", "其他"]
    let moods = ["积极", "平稳", "焦虑", "低落"]

    var filtered: [TalkItem] {
        store.talks.filter { t in
            (memberFilter == -1 || t.memberId == memberFilter) &&
            (categoryFilter == "全部" || t.category == categoryFilter)
        }
    }

    var selected: TalkItem? { store.talks.first { $0.id == selectedId } }

    var pendingCount: Int { store.talks.filter { $0.isPending }.count }

    var body: some View {
        V3Page {
            V3StatusRail {
                V3LeadPill("员工沟通")
                V3Pill("谈话", count: "\(store.talks.count)")
                if pendingCount > 0 {
                    V3Pill("待跟进", count: "\(pendingCount)", dot: V3Color.warning)
                }
                Spacer(minLength: 8)
                V3Button("新建谈话", systemName: "plus", kind: .primary) {
                    commitDraftIfDirty()
                    showNewSheet = true
                }
            }

            V3Panel(fill: true) {
                HStack(spacing: 0) {
                    listColumn
                    Rectangle().fill(V3Color.line).frame(width: 1)
                    detailColumn
                }
                .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear {
            if selectedId == 0, !isNew, let first = store.talks.first {
                selectedId = first.id
                syncDraft(first)
            }
        }
        .onChange(of: transcriber.transcript) { text in
            if !text.isEmpty { draftSummary = text; summaryEditing = true }
        }
        .overlay {
            if showNewSheet {
                ZStack {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                        .onTapGesture { showNewSheet = false }
                    V3NewTalkModal(defaultMemberId: store.members.first?.id ?? 0,
                                   defaultDate: DateUtil.now(),
                                   onSave: { input in
                                       showNewSheet = false
                                       submitNewTalk(input)
                                   },
                                   onClose: { showNewSheet = false })
                        .padding(24)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: showNewSheet)
    }

    /// 「新建谈话」模态提交：先落库一条待沟通记录，再选中进详情（可继续生成 AI 方案）。
    private func submitNewTalk(_ input: NewTalkInput) {
        var t = TalkItem()
        t.memberId = input.memberId
        t.talkDate = input.talkDate
        t.category = input.category
        t.mood = input.mood
        t.goal = input.goal
        t.status = "待沟通"
        let id = store.saveTalk(t)
        if id != 0 {
            selectedId = id
            isNew = false
            if let saved = store.talks.first(where: { $0.id == id }) {
                syncDraft(saved)
            } else {
                applyNewTalkDraft(input)
            }
            if input.genPlan { Task { await preparePlan() } }
        } else {
            // 在线模式：写入是异步回写，先展示草稿并等刷新后选中刚建的那条
            selectedId = 0
            isNew = true
            applyNewTalkDraft(input)
            Task {
                for _ in 0..<20 {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    if let created = store.talks
                        .filter({ $0.memberId == input.memberId && $0.talkDate == input.talkDate
                                  && $0.goal == input.goal && $0.status == "待沟通" })
                        .max(by: { $0.id < $1.id }) {
                        selectedId = created.id
                        isNew = false
                        syncDraft(created)
                        if input.genPlan { await preparePlan() }
                        return
                    }
                }
            }
        }
    }

    private func applyNewTalkDraft(_ input: NewTalkInput) {
        draftMemberId = input.memberId
        draftDate = input.talkDate
        draftPlace = ""
        draftCategory = input.category
        draftMood = input.mood
        draftParticipants = ""
        draftSummary = ""
        draftAdvice = ""
        adviceEditing = false
        summaryEditing = true
        draftGoal = input.goal
        draftPlan = ""
        draftPoints = []
        draftResult = ""
        draftStatus = "待沟通"
        planHint = ""
        reviewHint = ""
        transcriber.reset()
        aiHint = ""
    }

    // MARK: - 左：谈话列表（CSS .talk-list / .talk-item）

    private var listColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Menu {
                    Button("全部成员") { memberFilter = -1 }
                    Divider()
                    ForEach(store.members) { m in
                        Button(m.name) { memberFilter = m.id }
                    }
                } label: {
                    filterLabel(memberFilter == -1 ? "全部成员" : (store.members.first { $0.id == memberFilter }?.name ?? "全部成员"))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Menu {
                    Button("全部类型") { categoryFilter = "全部" }
                    Divider()
                    ForEach(categories, id: \.self) { c in
                        Button(c) { categoryFilter = c }
                    }
                } label: {
                    filterLabel(categoryFilter == "全部" ? "全部类型" : categoryFilter)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer(minLength: 0)
            }

            ScrollView(showsIndicators: false) {
                VStack(spacing: 8) {
                    if filtered.isEmpty {
                        V3EmptyHint(text: "还没有谈话记录",
                                    detail: "点右上角「新建谈话」，把和成员的 1on1 沉淀下来")
                            .padding(.top, 2)
                    }
                    ForEach(filtered) { t in
                        let member = store.members.first { $0.id == t.memberId }
                        TalkListRow(talk: t,
                                    memberName: member?.name.isEmpty == false ? member!.name : "未关联成员",
                                    selected: selectedId == t.id) {
                            commitDraftIfDirty()   // 先落库当前草稿，防止 AI 生成结果因未保存而丢失
                            selectedId = t.id
                            isNew = false
                            syncDraft(t)
                        }
                        .contextMenu {
                            Button("删除", role: .destructive) {
                                store.deleteTalk(t.id)
                                if selectedId == t.id { selectedId = 0 }
                            }
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .padding(14)
        .frame(width: 280, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func filterLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text2)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(V3Color.text3)
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(V3Color.line, lineWidth: 1))
    }

    // MARK: - 右：详情

    private var detailColumn: some View {
        Group {
            if isNew || selected != nil {
                detailEditor
            } else {
                VStack {
                    V3EmptyHint(text: "选择一条谈话",
                                detail: "左侧点开任意一条记录，可以在这里补充摘要与后续建议")
                }
                .padding(.horizontal, 24)
                .padding(.top, 40)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 谈话列表项（CSS .talk-item：12 padding / 12 圆角 / 选中白卡 + 细描边 + 轻影）

private struct TalkListRow: View {
    let talk: TalkItem
    let memberName: String
    let selected: Bool
    let onSelect: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(memberName)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                V3Tag(talk.mood.isEmpty ? "平稳" : talk.mood, tone: moodTone)
                if talk.isPending {
                    V3Tag("待沟通", tone: .todo)
                }
                Spacer(minLength: 0)
            }
            Text(subtitle)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                .fill(selected ? V3Color.surface : (hovering ? Color.white.opacity(0.7) : Color.clear))
        }
        .overlay {
            RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                .strokeBorder(selected ? V3Color.line : Color.clear, lineWidth: 1)
        }
        .shadow(color: selected ? V3Color.shadowTask : .clear, radius: 4, x: 0, y: 2)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hovering = $0 }
    }

    private var subtitle: String {
        let goal = talk.goal.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        let tail = goal.isEmpty ? talk.category : goal
        return talk.talkDate.isEmpty ? tail : "\(talk.talkDate) · \(tail)"
    }

    private var moodTone: V3Tag.Tone {
        switch talk.mood {
        case "积极": return .done
        case "焦虑": return .todo
        case "低落": return .high
        default: return .neutral
        }
    }
}
