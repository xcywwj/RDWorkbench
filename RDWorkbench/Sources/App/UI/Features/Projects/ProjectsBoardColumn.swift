import SwiftUI

// 看板的一列、落位槽、可拖拽卡片与任务卡：纯展示 + 手势回调，本身不直接改数据。
// 数据来源：由上层 TasksView 传入的任务数组、拖拽状态与 frame 回调。
// 维护注意：被拖起的卡片高度动画归零（原地让位），但视图身份不能销毁，否则手势会断；
//          ForEach 用 Slot 包一层是为了保持 id 稳定，改插入顺序逻辑前先确认 slot 编号的含义。
// v3：列 / 卡片尺寸按 sub.css 的 .kcol / .kcard 还原；看板改为 4 列等宽自适应（不再固定 276pt）。

/// 列头圆点颜色：待办=灰 / 进行中=蓝 / 待评审=琥珀 / 延后处理=红 / 已完成=绿。
func taskBoardDotColor(_ status: String) -> Color {
    switch status {
    case "进行中": return V3Color.info
    case "待评审": return V3Color.warning
    case "延后处理": return V3Color.danger
    case "已完成": return V3Color.success
    default: return V3Color.text3
    }
}

struct TaskColumn: View {
    let title: String
    let tasks: [TaskItem]
    /// 当前是否为拖拽落位列
    let isTarget: Bool
    /// 正在被拖起的卡片 id（在本列时需把它折叠起来）
    let dragID: Int64?
    /// 落位槽的位置（相对「非拖拽卡片」的序号；nil = 本列没有落位槽）
    let gapIndex: Int?
    /// 落位槽高度 = 被拖卡片原始高度
    let gapHeight: CGFloat
    let onEdit: (TaskItem) -> Void
    let onFrame: (CGRect) -> Void
    let onCardFrame: (Int64, CGRect) -> Void
    let onDragChanged: (TaskItem, DragGesture.Value) -> Void
    let onDragEnded: () -> Void
    @EnvironmentObject var store: Store

    /// 为了保留 ForEach 的稳定性，给每个槽位一个轻量包装：
    /// `slot` 为该卡片在「排除被拖卡片后」的序号，被拖卡片自身为 -1。
    private struct Slot: Identifiable {
        let id: Int64
        let slot: Int
        let item: TaskItem
    }

    private var slots: [Slot] {
        var result: [Slot] = []
        var k = 0
        for t in tasks {
            if let dragID, t.id == dragID {
                result.append(Slot(id: t.id, slot: -1, item: t))
            } else {
                result.append(Slot(id: t.id, slot: k, item: t))
                k += 1
            }
        }
        return result
    }

    private var displayCount: Int {
        tasks.count + ((isTarget && dragID != nil && !tasks.contains { $0.id == dragID }) ? 1 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // .kh：圆点 + 列名 + 右侧等宽计数，底部 1px 分隔线
            HStack(spacing: 8) {
                Circle().fill(taskBoardDotColor(title)).frame(width: 7, height: 7)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V3Color.text)
                Spacer(minLength: 4)
                Text("\(displayCount)")
                    .font(V3Font.num(11))
                    .foregroundStyle(V3Color.text3)
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
            .overlay(alignment: .bottom) {
                Rectangle().fill(V3Color.line).frame(height: 1)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(slots) { s in
                        if s.slot >= 0, s.slot == gapIndex {
                            DropSlot(height: gapHeight)
                        }
                        DraggableTaskCard(
                            task: s.item,
                            isDragging: s.slot < 0,
                            onFrame: { onCardFrame(s.item.id, $0) },
                            onDragChanged: { onDragChanged(s.item, $0) },
                            onDragEnded: onDragEnded,
                            onEdit: { onEdit(s.item) }
                        )
                    }
                    // 拖到整列末尾时的落位槽（othersCount = 本列除被拖卡片外的数量）
                    if let gapIndex, gapIndex >= tasks.filter({ $0.id != dragID }).count {
                        DropSlot(height: gapHeight)
                    }
                    if tasks.isEmpty && gapIndex == nil {
                        V3EmptyHint(text: "暂无任务", detail: "把卡片拖进来")
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                .fill(isTarget ? V3Color.brand.opacity(0.09) : Color.white.opacity(0.42))
        }
        .overlay {
            RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                .strokeBorder(isTarget ? V3Color.brand : V3Color.line, lineWidth: 1)
        }
        .animation(.easeOut(duration: 0.15), value: isTarget)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(boardSpaceName))
        } action: { onFrame($0) }
    }
}

/// 落位槽：拖拽时指示卡片将插入的位置，高度与被拖卡片一致
struct DropSlot: View {
    let height: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
            .fill(V3Color.brand.opacity(0.07))
            .overlay {
                RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                    .strokeBorder(V3Color.brand.opacity(0.4),
                                  style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [5, 4]))
            }
            .frame(height: max(height, 44))
            .transition(.asymmetric(
                insertion: .scale(scale: 0.94, anchor: .top).combined(with: .opacity),
                removal: .scale(scale: 0.94, anchor: .top).combined(with: .opacity)
            ))
    }
}

/// 可拖拽的任务卡：拖拽期间自身高度动画归零（让位），并把手势持续回调给看板
struct DraggableTaskCard: View {
    let task: TaskItem
    let isDragging: Bool
    let onFrame: (CGRect) -> Void
    let onDragChanged: (DragGesture.Value) -> Void
    let onDragEnded: () -> Void
    let onEdit: () -> Void
    @EnvironmentObject var store: Store
    @State private var hovering = false

    var body: some View {
        TaskCard(task: task)
            .frame(height: isDragging ? 0 : nil)
            .clipped()
            .opacity(isDragging ? 0.02 : 1)
            // .kcard:hover { translateY(-2px); box-shadow 0 8px 20px rgba(31,38,80,.12) }
            .offset(y: (hovering && !isDragging) ? -2 : 0)
            .shadow(color: (hovering && !isDragging) ? V3Color.text.opacity(0.12) : .clear,
                    radius: 10, x: 0, y: 8)
            .animation(.easeOut(duration: 0.16), value: hovering)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture { onEdit() }
            .contextMenu {
                ForEach(TaskStatus.all, id: \.self) { s in
                    Button(s) { store.setTaskStatus(task.id, s) }
                }
                Button("删除", role: .destructive) { store.deleteTask(task.id) }
            }
            // 手指/鼠标按住移动超过 4pt 才算拖拽，避免误触点击
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(boardSpaceName))
                    .onChanged(onDragChanged)
                    .onEnded { _ in onDragEnded() }
            )
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(boardSpaceName))
            } action: { onFrame($0) }
            .animation(.spring(response: 0.34, dampingFraction: 0.78), value: isDragging)
    }
}

/// 任务白卡（对应 .kcard）：优先给「标题 / 项目 / 负责人 / 截止日 / 下一步」，
/// 实施记录与验收证据留在详情弹窗里（卡面只取 1 行摘要，不铺长文）。
struct TaskCard: View {
    let task: TaskItem
    @EnvironmentObject var store: Store

    private var projectName: String {
        store.projects.first { $0.id == task.projectId }?.name ?? ""
    }

    private var nextStep: String {
        let s = MDParser.compact(task.detail).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.count > 48 ? String(s.prefix(48)) + "…" : s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                V3Tag.priority(task.priority)
                if !projectName.isEmpty {
                    Text(projectName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Text(task.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(V3Color.text)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !nextStep.isEmpty {
                Text("下一步：" + nextStep)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                V3Tag(task.assignee.isEmpty ? "未指派" : task.assignee, tone: .neutral)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !task.dueDate.isEmpty {
                    Text(task.dueDate)
                        .font(V3Font.num(10, .medium))
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                }
            }
            .padding(.top, 4)
            .overlay(alignment: .top) {
                Rectangle().fill(V3Color.line).frame(height: 1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3SolidCard()
        .contentShape(Rectangle())
    }
}

/// 列表模式的一行（设计稿仅给了「看板 / 列表」切换，列表行沿用 v3 白卡 + 同一套 tag / 字体）。
struct TaskListRow: View {
    let task: TaskItem
    let projectName: String

    var body: some View {
        HStack(spacing: 10) {
            V3Tag.priority(task.priority)
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !projectName.isEmpty {
                        Text(projectName)
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.text3)
                            .lineLimit(1)
                    }
                    if !task.detail.isEmpty {
                        MarkdownInlineText(text: MDParser.compact(task.detail))
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.textFaint)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            if !task.assignee.isEmpty {
                Text(task.assignee)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }
            V3Tag.status(task.status)
            if !task.dueDate.isEmpty {
                Text(task.dueDate)
                    .font(V3Font.num(10, .medium))
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3SolidCard()
        .help(task.assignee.isEmpty ? "未指派" : task.assignee)
    }
}
