import SwiftUI

// 任务看板页（v3「Atmosphere」）：状态胶囊条 + 玻璃面板（工作流 / 看板·列表）+ 4 列等宽看板。
// 数据来源：Store.tasks / projects；状态与顺序变更走 store.moveTask，一次落库。
// 维护注意：拖拽依赖命名坐标空间 + 每张卡的 frame 计算落位，boardSpaceName 会被
//          ProjectsBoardColumn.swift 的列和卡片共用，所以只能定义在这里且必须是 internal；
//          手势最小距离 4pt 是防误触的，调小会让「点击编辑」变成「拖拽」。
//          设计稿的 4 列是 TaskStatus.open；已完成 / 废弃任务列仅在确有任务时追加，避免旧数据消失。

// MARK: - 任务看板

// MARK: - 看板拖拽

/// 拖拽会话上下文。
/// 被拖起的卡片在原位置原地折叠（高度动画归零），目标列则插入一块等高的虚线
/// 「落位槽」来表示 will-drop 的位置；因为源卡片的视图身份始终没有被销毁重建，
/// 手势可以稳定地连续回调，同时其它卡片会由 SwiftUI 自动补出让位动画。
///
/// 可见性说明：拆分文件前这两个常量是 fileprivate，现在列 / 卡片在
/// ProjectsBoardColumn.swift 里也要用同一个命名坐标空间，所以改成 internal；
/// 语义没变——全模块只有看板这几个视图引用它们，不要另起一个同名坐标空间。
let boardSpaceName = "RDBoardSpace"

private struct BoardDrag {
    let task: TaskItem
    let startFrame: CGRect
    let grab: CGSize            // 指针相对卡片左上角的抓取偏移
    let sourceColumn: String
    let sourceIndex: Int
    var column: String          // 当前落位列
    var index: Int              // 落位列中的插入序号（不含被拖卡片自身）
    var location: CGPoint
}

/// 看板 / 列表 两种视图模式（对应设计稿面板头部的分段控件）。
private enum BoardMode: String, CaseIterable, Hashable {
    case kanban = "看板"
    case list = "列表"
}

/// 看板快捷视图：全部 / 我负责 / 今天到期 / 等我评审（与项目筛选叠加，全部项目仍可查看）。
private enum TaskQuickFilter: String, CaseIterable, Hashable {
    case all = "全部"
    case mine = "我负责"
    case today = "今天到期"
    case review = "等我评审"
}

struct TasksView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var app: AppState
    @EnvironmentObject var remote: RemoteSession
    @State private var showForm = false
    @State private var editing = TaskItem()
    @State private var editingVersion: Int64?
    @State private var projectFilter: Int64 = -1
    @State private var quickFilter: TaskQuickFilter = .all
    /// 首页「还有 N 条 →」带入的某天筛选（yyyy-MM-dd）
    @State private var dateFilter: String?
    @State private var mode: BoardMode = .kanban

    @State private var drag: BoardDrag?
    @State private var cardFrames: [Int64: CGRect] = [:]
    @State private var columnFrames: [String: CGRect] = [:]

    private var visible: [TaskItem] {
        var rows = store.tasks.filter { projectFilter == -1 || $0.projectId == projectFilter }
        if let dateFilter { rows = rows.filter { $0.dueDate == dateFilter } }
        switch quickFilter {
        case .all:
            break
        case .mine:
            let nick = remote.user?.nickname ?? ""
            let name = remote.user?.username ?? ""
            rows = rows.filter { !$0.assignee.isEmpty && ($0.assignee == nick || $0.assignee == name) }
        case .today:
            rows = rows.filter { TaskStatus.open.contains($0.status) && $0.dueDate == DateUtil.today() }
        case .review:
            rows = rows.filter { $0.status == "待评审" }
        }
        return rows
    }

    private func tasks(in col: String) -> [TaskItem] {
        visible.filter { $0.status == col }
    }

    private func count(_ status: String) -> Int {
        visible.filter { $0.status == status }.count
    }

    /// 设计稿固定 4 列：待办 / 进行中 / 待评审 / 延后处理。
    /// 已完成、废弃任务只在有数据时追加成额外列，保留旧看板的全部任务可见性。
    private var columns: [String] {
        let open = TaskStatus.open
        let extras = TaskStatus.all.filter { s in
            !open.contains(s) && visible.contains(where: { $0.status == s })
        }
        return open + extras
    }

    /// 卡片在所属列内的自然序号（把自身排除后，正好等于它前面的同类卡片数）
    private func index(of id: Int64, in col: String) -> Int {
        tasks(in: col).firstIndex { $0.id == id } ?? 0
    }

    private var filterTitle: String {
        if projectFilter == -1 { return "全部项目" }
        return store.projects.first { $0.id == projectFilter }?.name ?? "全部项目"
    }

    private func openEditor(_ task: TaskItem) {
        editing = task
        editingVersion = RemoteBridge.shared.snapshot?.tasks.first { $0.id == task.id }?.version
        showForm = true
    }

    private func newTask() {
        editing = TaskItem(projectId: projectFilter == -1 ? (store.projects.first?.id ?? 0) : projectFilter)
        editingVersion = nil
        showForm = true
    }

    var body: some View {
        V3Page {
            V3StatusRail {
                V3LeadPill("任务看板")
                V3Pill("待办", count: "\(count("待办"))")
                V3Pill("进行中", count: "\(count("进行中"))")
                V3Pill("待评审", count: "\(count("待评审"))")
                V3SegmentedControl(options: TaskQuickFilter.allCases, selection: $quickFilter) { $0.rawValue }
                if let dateFilter {
                    Button { self.dateFilter = nil } label: {
                        Text("仅 \(dateFilter) ×")
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.brand)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 8)
                TaskProjectFilterMenu(title: filterTitle, projects: store.projects, selection: $projectFilter)
                V3Button("新建任务", systemName: "plus", kind: .primary) { newTask() }
            }

            V3Panel(fill: true) {
                VStack(spacing: 0) {
                    V3PanelHeader("工作流") {
                        V3SegmentedControl(options: BoardMode.allCases, selection: $mode) { $0.rawValue }
                    }
                    if mode == .kanban {
                        kanban
                    } else {
                        taskList
                    }
                }
            }
        }
        .sheet(isPresented: $showForm) {
            TaskForm(item: $editing) { saved in
                await store.saveTaskAndWait(saved, version: editingVersion)
            } onCancel: {
                showForm = false
            }
        }
        .onAppear { consumePendingTask(); consumePendingDate() }
        .onChange(of: app.pendingOpenTaskId) { _, _ in consumePendingTask() }
        .onChange(of: app.pendingTaskDate) { _, _ in consumePendingDate() }
    }

    /// 首页「还有 N 条 →」带入的日期筛选：消费后清空，避免下次进看板还带着旧筛选
    private func consumePendingDate() {
        guard let day = app.pendingTaskDate else { return }
        app.pendingTaskDate = nil
        dateFilter = day
    }

    /// 确认卡「打开任务」/ 邮件回执的直达：切入任务看板后打开对应任务详情
    private func consumePendingTask() {
        guard let id = app.pendingOpenTaskId else { return }
        app.pendingOpenTaskId = nil
        guard let task = store.tasks.first(where: { $0.id == id }) else { return }
        openEditor(task)
    }

    // MARK: 看板

    private var kanban: some View {
        ZStack(alignment: .topLeading) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(columns, id: \.self) { col in
                    TaskColumn(
                        title: col,
                        tasks: tasks(in: col),
                        isTarget: drag?.column == col,
                        dragID: drag?.task.id,
                        gapIndex: (drag?.column == col) ? drag?.index : nil,
                        gapHeight: drag?.startFrame.height ?? 0,
                        onEdit: { task in openEditor(task) },
                        onFrame: { columnFrames[col] = $0 },
                        onCardFrame: { cardFrames[$0] = $1 },
                        onDragChanged: { updateDrag(task: $0, value: $1) },
                        onDragEnded: { commitDrag() }
                    )
                    .environmentObject(store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            liftedCard
        }
        .coordinateSpace(name: boardSpaceName)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 列表

    private var taskList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                ForEach(visible) { task in
                    TaskListRow(
                        task: task,
                        projectName: store.projects.first { $0.id == task.projectId }?.name ?? ""
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { openEditor(task) }
                    .contextMenu {
                        ForEach(TaskStatus.all, id: \.self) { s in
                            Button(s) { store.setTaskStatus(task.id, s) }
                        }
                        Button("删除", role: .destructive) { store.deleteTask(task.id) }
                    }
                }
                if visible.isEmpty {
                    V3EmptyHint(text: "暂无任务", detail: "点击右上角「新建任务」开始")
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: 浮起的卡片（跟随指针）

    @ViewBuilder
    private var liftedCard: some View {
        if let ctx = drag {
            TaskCard(task: ctx.task)
                .frame(width: max(ctx.startFrame.width, 200))
                .shadow(color: V3Color.shadowFloat, radius: 18, x: 0, y: 14)
                .rotationEffect(.degrees(0.9), anchor: .center)
                .scaleEffect(1.04)
                .opacity(0.97)
                .offset(x: ctx.location.x - ctx.grab.width, y: ctx.location.y - ctx.grab.height)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    // MARK: 拖拽过程

    private func updateDrag(task: TaskItem, value: DragGesture.Value) {
        if drag == nil {
            let frame = cardFrames[task.id] ?? CGRect(x: 0, y: 0, width: 240, height: 96)
            let sourceIndex = index(of: task.id, in: task.status)
            drag = BoardDrag(
                task: task,
                startFrame: frame,
                grab: CGSize(width: value.startLocation.x - frame.minX,
                             height: value.startLocation.y - frame.minY),
                sourceColumn: task.status,
                sourceIndex: sourceIndex,
                column: task.status,
                index: sourceIndex,
                location: value.location
            )
            return
        }
        guard var ctx = drag else { return }

        // 1) 命中目标列：只看横坐标，指针在这一列的纵向区间内都算命中
        var target = ctx.column
        for col in columns {
            if let f = columnFrames[col], value.location.x >= f.minX, value.location.x <= f.maxX {
                target = col
                break
            }
        }

        // 2) 用「浮起卡片的纵向中线」作为探针，数前面有多少张卡片的中线在它上面
        let probeY = value.location.y - ctx.grab.height + ctx.startFrame.height / 2
        let candidates = tasks(in: target).filter { $0.id != ctx.task.id }
        var newIndex = 0
        for c in candidates {
            if let f = cardFrames[c.id], probeY > f.midY { newIndex += 1 }
        }
        newIndex = max(0, min(newIndex, candidates.count))

        ctx.location = value.location
        ctx.column = target
        ctx.index = newIndex

        if target != drag?.column || newIndex != drag?.index {
            // 让位动画：卡片之间以此插补到新位置
            withAnimation(.spring(response: 0.34, dampingFraction: 0.74, blendDuration: 0)) {
                drag = ctx
            }
        } else {
            drag = ctx
        }
    }

    private func commitDrag() {
        guard let ctx = drag else { return }
        if ctx.column != ctx.sourceColumn || ctx.index != ctx.sourceIndex {
            store.moveTask(ctx.task.id, to: ctx.column, index: ctx.index)
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
            drag = nil
        }
    }
}

// MARK: - 项目筛选按钮（设计稿：status-rail 上的「全部项目」次要按钮）

/// 以 v3 次要按钮外观呈现的项目筛选菜单；选中具体项目后按钮文案显示项目名。
private struct TaskProjectFilterMenu: View {
    let title: String
    let projects: [Project]
    @Binding var selection: Int64
    @State private var hovering = false

    var body: some View {
        Menu {
            Button("全部项目") { selection = -1 }
            Divider()
            ForEach(projects) { p in
                Button(p.name) { selection = p.id }
            }
        } label: {
            HStack(spacing: 7) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(hovering ? V3Color.brand : V3Color.text)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background {
                RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .fill(hovering ? V3Color.surface : Color.white.opacity(0.70))
            }
            .overlay {
                RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .strokeBorder(hovering ? V3Color.brandLine : V3Color.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
    }
}
