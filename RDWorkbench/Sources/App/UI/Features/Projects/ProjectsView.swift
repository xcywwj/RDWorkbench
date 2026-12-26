import SwiftUI

// 项目管理列表页（v3「Atmosphere」）：状态胶囊条 + 两列项目卡网格 + 状态分段筛选。
// 点卡片打开项目详情弹窗（ProjectDetailView）；右键可编辑 / 删除；+ 新建项目走 ProjectForm。
// 数据来源：Store.projects / tasks（本机 SQLite 或在线同步），进度、风险、负责人均直接来自 Project 模型。
// 维护注意：这张网格是项目的唯一入口，卡片布局改动会同时影响用户对「新建 / 编辑」弹窗的预期；
//          表单已拆到 ProjectFormSheet.swift，任务看板在 ProjectsBoardView.swift，别再往本文件塞业务。
//          设计稿分段为 全部 / 进行中 / 已归档；这里「已归档」= 已完成 + 已暂停（不再逐状态筛选）。

// MARK: - 项目管理

private enum ProjectFilter: String, CaseIterable, Hashable {
    case all = "全部"
    case active = "进行中"
    case archived = "已归档"
}

struct ProjectsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var remote: RemoteSession
    @State private var showForm = false
    @State private var editing = Project()
    @State private var detailProject: Project?
    @State private var filter: ProjectFilter = .all

    private var activeCount: Int {
        store.projects.filter { $0.status == "进行中" }.count
    }

    private var filtered: [Project] {
        switch filter {
        case .all: return store.projects
        case .active: return store.projects.filter { $0.status == "进行中" }
        case .archived: return store.projects.filter { $0.status == "已完成" || $0.status == "已暂停" }
        }
    }

    private func newProject() {
        editing = Project()
        showForm = true
    }

    var body: some View {
        V3Page {
            V3StatusRail {
                V3LeadPill("项目管理")
                V3Pill("项目", count: "\(store.projects.count)")
                V3Pill("进行中", count: "\(activeCount)")
                Spacer(minLength: 8)
                V3SegmentedControl(options: ProjectFilter.allCases, selection: $filter) { $0.rawValue }
                V3Button("新建项目", systemName: "plus", kind: .primary) { newProject() }
            }

            grid
        }
        .sheet(item: $detailProject) { p in
            ProjectDetailView(project: p)
                .environmentObject(store)
                .environmentObject(remote)
        }
        .sheet(isPresented: $showForm) {
            ProjectForm(item: $editing) { saved in
                await store.saveProjectAndWait(saved)
            } onCancel: { showForm = false }
        }
        // 自动化验证用：--new-project 直接打开新建项目弹窗
        .onAppear {
            if CommandLine.arguments.contains("--new-project"), !showForm {
                editing = Project()
                showForm = true
            }
        }
    }

    // MARK: 两列项目卡网格（.grid2：2 列 / gap 14）

    @ViewBuilder
    private var grid: some View {
        if filtered.isEmpty {
            VStack(spacing: 12) {
                V3EmptyHint(
                    text: filter == .all ? "还没有项目" : "当前筛选下没有项目",
                    detail: filter == .all ? "点击右上角「新建项目」开始" : nil
                )
                V3Button("新建项目", systemName: "plus", kind: .secondary) { newProject() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 14, alignment: .top),
                        GridItem(.flexible(), spacing: 14, alignment: .top)
                    ],
                    alignment: .leading,
                    spacing: 14
                ) {
                    ForEach(filtered) { p in
                        ProjectCard(project: p, tasks: store.tasks.filter { $0.projectId == p.id })
                            .contentShape(Rectangle())
                            .onTapGesture { detailProject = p }
                            .contextMenu {
                                Button("编辑") { editing = p; showForm = true }
                                Button("删除", role: .destructive) { store.deleteProject(p.id) }
                            }
                    }
                }
                .padding(.bottom, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// 项目白卡（对应 .proj-card）：名称 + 状态 tag / 描述 / 进度行 + 进度条 / 负责人 · N 条记录 + 日期。
struct ProjectCard: View {
    let project: Project
    let tasks: [TaskItem]

    private var statusTone: V3Tag.Tone {
        switch project.status {
        case "进行中": return .doing
        case "待评审": return .todo
        case "已完成": return .done
        default: return .neutral
        }
    }

    /// 设计稿进度条：进行中 = 品牌色；待评审 = 琥珀（.progress i.warm）。
    private var progressTint: Color {
        project.status == "待评审" ? V3Color.accent : V3Color.brand
    }

    /// 底部日期：优先截止日期，其次开始日期（状态为 0% 等未填截止时仍有日期可看）。
    private var footDate: String {
        if !project.dueDate.isEmpty { return project.dueDate }
        return project.startDate.isEmpty ? "—" : project.startDate
    }

    private var doneCount: Int {
        tasks.filter { $0.status == "已完成" }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // .proj-top
            HStack(spacing: 10) {
                Text(project.name.isEmpty ? "未命名项目" : project.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if !project.risk.isEmpty {
                    V3Tag("风险", tone: .high)
                        .help("风险：\(project.risk)")
                }
                V3Tag(project.status, tone: statusTone)
            }

            // .proj-desc
            MarkdownInlineText(text: project.summary.isEmpty ? "暂无说明" : MDParser.compact(project.summary))
                .font(V3Font.caption)
                .foregroundStyle(project.summary.isEmpty ? V3Color.textFaint : V3Color.text3)
                .lineSpacing(2)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .topLeading)

            // .proj-meta + .progress
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("进度")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                    Spacer(minLength: 8)
                    Text("\(project.progress)%")
                        .font(V3Font.num(12, .semibold))
                        .foregroundStyle(V3Color.text)
                }
                V3ProgressBar(value: Double(project.progress) / 100, tint: progressTint)
            }

            // .proj-foot
            HStack(spacing: 8) {
                Text("\(project.owner.isEmpty ? "未指派" : project.owner) · \(tasks.count) 条记录")
                    .font(V3Font.microRegular)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(footDate)
                    .font(V3Font.microRegular)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }
            .padding(.top, 10)
            .overlay(alignment: .top) {
                Rectangle().fill(V3Color.line).frame(height: 1)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v3SolidCard()
        .help("周期 \(project.startDate.isEmpty ? "未设置" : project.startDate) → \(project.dueDate.isEmpty ? "未设置" : project.dueDate) · 已完成 \(doneCount)/\(tasks.count) 个任务")
    }
}
