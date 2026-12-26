import SwiftUI

// 首页下部两栏（CSS .lower：grid-template-columns: 7fr 5fr; gap: 20px）
//   · 左「最近变动」：无框玻璃底 + 分隔线列表（最近更新的 4 条任务）
//   · 右「待处理项目」：进行中 / 待评审项目，进度条 + 条数

struct HomeLowerPanels: View {
    let tasks: [TaskItem]
    let projects: [Project]
    let onOpenTasks: () -> Void

    var body: some View {
        HomeTwoColumnLayout(spacing: 20, leftFraction: 7.0 / 12.0) {
            HomeRecentChanges(tasks: tasks, projects: projects, onOpenAll: onOpenTasks)
            HomePendingProjects(projects: projects, tasks: tasks)
        }
    }
}

/// 7:5 两栏、等高拉伸（对应 CSS grid 的默认 stretch）。
private struct HomeTwoColumnLayout: Layout {
    var spacing: CGFloat = 20
    var leftFraction: CGFloat = 7.0 / 12.0

    private func columnWidths(_ total: CGFloat) -> (CGFloat, CGFloat) {
        let avail = max(0, total - spacing)
        let left = avail * leftFraction
        return (left, avail - left)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let (lw, rw) = columnWidths(width)
        let lh = subviews[0].sizeThatFits(ProposedViewSize(width: lw, height: nil)).height
        let rh = subviews[1].sizeThatFits(ProposedViewSize(width: rw, height: nil)).height
        return CGSize(width: width, height: max(lh, rh))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (lw, rw) = columnWidths(bounds.width)
        let h = bounds.height
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY),
                          anchor: .topLeading,
                          proposal: ProposedViewSize(width: lw, height: h))
        subviews[1].place(at: CGPoint(x: bounds.minX + lw + spacing, y: bounds.minY),
                          anchor: .topLeading,
                          proposal: ProposedViewSize(width: rw, height: h))
    }
}

// MARK: - 最近变动

private struct HomeRecentChanges: View {
    let tasks: [TaskItem]
    let projects: [Project]
    let onOpenAll: () -> Void

    private var recent: [TaskItem] {
        tasks.filter { !$0.updatedAt.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("最近变动")
                    .font(V3Font.h2)
                    .foregroundStyle(V3Color.text)
                Spacer(minLength: 8)
                Text("\(tasks.count) 条")
                    .font(V3Font.num(12))
                    .foregroundStyle(V3Color.text3)
                V3LinkButton("全部 →", action: onOpenAll)
            }
            .padding(.bottom, 6)

            if recent.isEmpty {
                V3EmptyHint(text: "还没有任务变动", detail: "新建或更新任务后，这里会出现最近记录")
                    .padding(.top, 6)
            } else {
                ForEach(Array(recent.prefix(4).enumerated()), id: \.element.id) { index, task in
                    row(task)
                    if index < min(recent.count, 4) - 1 {
                        Rectangle().fill(V3Color.line).frame(height: 1)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.46))
        .clipShape(RoundedRectangle(cornerRadius: V3Metric.panelRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: V3Metric.panelRadius, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1)
        }
    }

    private func row(_ task: TaskItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(dotColor(task.status))
                .frame(width: 7, height: 7)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(subtitle(task))
                    .font(.system(size: 11))
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Text(shortDate(task.updatedAt))
                .font(V3Font.num(11))
                .foregroundStyle(V3Color.text3)
                .fixedSize()
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func subtitle(_ task: TaskItem) -> String {
        let project = projects.first { $0.id == task.projectId }?.name ?? ""
        let source = !project.isEmpty ? project : (task.assignee.isEmpty ? "任务" : task.assignee)
        return "\(source) · \(task.status)"
    }

    private func dotColor(_ status: String) -> Color {
        switch status {
        case "进行中": return V3Color.info
        case "已完成": return V3Color.brandAccent
        case "待评审": return V3Color.warning
        case "待办": return V3Color.accent
        default: return V3Color.brandAccent
        }
    }

    private func shortDate(_ stamp: String) -> String {
        guard stamp.count >= 10 else { return "—" }
        return String(stamp.dropFirst(5).prefix(5))
    }
}

// MARK: - 待处理项目

private struct HomePendingProjects: View {
    let projects: [Project]
    let tasks: [TaskItem]

    private var active: [Project] {
        projects.filter { $0.status == "进行中" || $0.status == "待评审" }
            .sorted { $0.progress < $1.progress }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("待处理项目")
                    .font(V3Font.h2)
                    .foregroundStyle(V3Color.text)
                Spacer(minLength: 8)
                Text("\(active.count)")
                    .font(V3Font.num(12))
                    .foregroundStyle(V3Color.text3)
            }
            .padding(.bottom, 6)

            if active.isEmpty {
                V3EmptyHint(text: "没有待处理项目", detail: "去项目管理里新建或推进项目")
                    .padding(.top, 6)
            } else {
                ForEach(Array(active.prefix(3).enumerated()), id: \.element.id) { index, project in
                    row(project)
                    if index < min(active.count, 3) - 1 {
                        Rectangle().fill(V3Color.line).frame(height: 1)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.46))
        .clipShape(RoundedRectangle(cornerRadius: V3Metric.panelRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: V3Metric.panelRadius, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1)
        }
    }

    private func row(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Text(project.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                V3Tag.status(project.status)
            }

            Text("进度 \(project.progress)% · \(count(of: project)) 条记录")
                .font(.system(size: 11))
                .foregroundStyle(V3Color.text3)
                .lineLimit(1)
                .padding(.top, 6)

            V3ProgressBar(value: Double(max(0, min(100, project.progress))) / 100.0,
                          tint: project.progress > 0 ? V3Color.accent : V3Color.brand)
                .padding(.top, 8)
        }
        .padding(.vertical, 12)
    }

    private func count(of project: Project) -> Int {
        tasks.filter { $0.projectId == project.id }.count
    }
}
