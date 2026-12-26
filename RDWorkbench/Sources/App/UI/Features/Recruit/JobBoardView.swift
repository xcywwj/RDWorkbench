import SwiftUI

// 招聘岗位页：在招 / 已关闭岗位的看板，以及「导入简历时选岗位」小弹窗。
// 数据来源：Store.jobs / candidates（本机 SQLite），岗位状态与简历的关联都直接落库。
// 维护注意：ImportJobPicker 也被「导入简历」主流程复用，选中项允许为 nil（跳过关联），
//          不要改成必选，否则一个岗位都没有时导入简历会被卡住。

// MARK: - 导入简历时选岗位

struct ImportJobPicker: View {
    let jobs: [JobItem]
    let fileName: String
    let onPick: (Int64?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("这份简历应聘哪个岗位？").font(.system(size: 14, weight: .semibold)).foregroundStyle(DSColor.text)
                Text(fileName.isEmpty ? "选择岗位后，AI 会按该岗位的职责要求评估" : "\(fileName) · 选择岗位后，AI 会按该岗位的职责要求评估")
                    .font(DSFont.caption).foregroundStyle(DSColor.textMuted)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(jobs) { j in
                        Button { onPick(j.id) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "briefcase").font(.system(size: 12)).foregroundStyle(DSColor.primary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(j.title).font(DSFont.bodyStrong).foregroundStyle(DSColor.text)
                                    if !j.summaryLine.isEmpty || !j.salary.isEmpty {
                                        Text([j.summaryLine, j.salary].filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(DSFont.micro).foregroundStyle(DSColor.textMuted)
                                    }
                                }
                                Spacer(minLength: 0)
                                Text("招 \(j.headcount) 人").font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).fill(DSColor.surface))
                            .overlay(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).stroke(DSColor.borderSoft, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 320)
            HStack {
                Button("暂不选岗位，先建档") { onPick(nil) }
                    .buttonStyle(.plain).font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                Spacer()
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(DSColor.bg)
    }
}

// 岗位是 AI 初筛的对照标准：一份简历可关联多个岗位，按岗位分别评估。
// 入口：简历管理 → 右上角「招聘岗位」。

struct JobBoardView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var selectedId: Int64 = 0
    @State private var isNew = false
    @State private var dTitle = ""
    @State private var dDept = ""
    @State private var dLevel = ""
    @State private var dHeadcount = 1
    @State private var dLocation = ""
    @State private var dSalary = ""
    @State private var dStatus = "招聘中"
    @State private var dJD = ""
    @State private var hint = ""

    private let statuses = ["招聘中", "已暂停", "已关闭"]
    private var selected: JobItem? { store.jobs.first { $0.id == selectedId } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(DSColor.borderSoft)
            HStack(spacing: 0) {
                listPane
                Divider().overlay(DSColor.borderSoft)
                editorPane
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: 920, height: 620)
        .background(DSColor.bg)
        .onAppear {
            if let first = store.jobs.first { pick(first) } else { newJob() }
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("招聘岗位").font(.system(size: 15, weight: .semibold)).foregroundStyle(DSColor.text)
                Text("岗位职责与要求会作为 AI 初筛的对照标准 · 共 \(store.jobs.count) 个")
                    .font(DSFont.caption).foregroundStyle(DSColor.textMuted)
            }
            Spacer()
            Button { newJob() } label: { Label("新建岗位", systemImage: "plus") }
                .buttonStyle(.dsSecondary)
            Button("完成") { dismiss() }
                .buttonStyle(.dsPrimary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: 左：岗位列表

    private var listPane: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                if store.jobs.isEmpty {
                    DSEmptyState(systemName: "briefcase",
                                 title: "还没有招聘岗位",
                                 message: "建一个岗位，填上职责与要求，AI 初筛才有对照标准。",
                                 actionTitle: "新建岗位") { newJob() }
                        .padding(.top, 40)
                }
                ForEach(store.jobs) { j in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(j.title.isEmpty ? "未命名岗位" : j.title)
                                .font(DSFont.bodyStrong)
                                .foregroundStyle(DSColor.text)
                                .lineLimit(1)
                            DSTag(text: j.status, tone: j.status == "招聘中" ? .success : (j.status == "已暂停" ? .warning : .neutral))
                            Spacer(minLength: 0)
                        }
                        if !j.summaryLine.isEmpty {
                            Text(j.summaryLine).font(DSFont.micro).foregroundStyle(DSColor.textMuted).lineLimit(1)
                        }
                        HStack(spacing: 6) {
                            Text("招 \(j.headcount) 人").font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                            if !j.salary.isEmpty {
                                Text(j.salary).font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                            }
                            Text("\(linkedCount(j.id)) 份简历").font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                            Spacer(minLength: 0)
                            if j.jd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text("缺 JD").font(DSFont.micro).foregroundStyle(DSColor.warningText)
                            }
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                            .fill(selectedId == j.id ? DSColor.primarySoft : DSColor.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                            .stroke(selectedId == j.id ? DSColor.primary.opacity(0.45) : DSColor.borderSoft, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { pick(j) }
                }
            }
            .padding(14)
        }
        .frame(width: 320)
    }

    private func linkedCount(_ jobId: Int64) -> Int {
        store.candidateJobMap.values.reduce(0) { $0 + ($1.contains(jobId) ? 1 : 0) }
    }

    // MARK: 右：岗位编辑

    private var editorPane: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(isNew ? "新建岗位" : "岗位信息")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(DSColor.text)
                    Spacer()
                    if !isNew, let j = selected {
                        Button(role: .destructive) { store.deleteJob(j.id); selectedId = 0; if let f = store.jobs.first { pick(f) } else { newJob() } } label: {
                            Text("删除").font(DSFont.caption)
                        }
                        .buttonStyle(.plain).foregroundStyle(DSColor.dangerText)
                    }
                }

                field("岗位名称（必填）") {
                    TextField("如：后端开发工程师", text: $dTitle).wbTextField()
                }
                HStack(alignment: .top, spacing: 12) {
                    field("部门") { TextField("如：研发中心", text: $dDept).wbTextField() }
                    field("级别") { TextField("如：P6 / 高级", text: $dLevel).wbTextField() }
                }
                HStack(alignment: .top, spacing: 12) {
                    field("招聘人数") {
                        TextField("1", value: $dHeadcount, format: .number)
                            .wbTextField()
                            .frame(width: 100)
                    }
                    field("工作地点") { TextField("如：深圳", text: $dLocation).wbTextField() }
                    field("薪资范围") { TextField("如：25-35K", text: $dSalary).wbTextField() }
                }
                field("招聘状态") {
                    HStack(spacing: 6) {
                        ForEach(statuses, id: \.self) { s in
                            Button { dStatus = s } label: {
                                Text(s)
                                    .font(DSFont.caption)
                                    .foregroundStyle(dStatus == s ? DSColor.primaryHover : DSColor.textMuted)
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background(
                                        RoundedRectangle(cornerRadius: DSRadius.tag + 2, style: .continuous)
                                            .fill(dStatus == s ? DSColor.primarySoft : DSColor.surfaceAlt)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: DSRadius.tag + 2, style: .continuous)
                                            .stroke(dStatus == s ? DSColor.primary.opacity(0.4) : DSColor.borderSoft, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("岗位职责与要求").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(DSColor.textMuted)
                    Text("AI 初筛时会把这段内容当作对照标准，写得越具体，评估越准（职责、必备技能、加分项、年限要求等）")
                        .font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                    TextEditor(text: $dJD)
                        .font(DSFont.body)
                        .scrollContentBackground(.hidden)
                        .frame(height: 210)
                        .padding(8)
                        .background(DSColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                .stroke(DSColor.border, lineWidth: 1)
                        )
                }

                HStack {
                    if !hint.isEmpty {
                        Text(hint).font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                    }
                    Spacer()
                    Button("保存岗位") { save() }.buttonStyle(.dsPrimary)
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(DSColor.textMuted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 动作

    private func newJob() {
        isNew = true
        selectedId = 0
        dTitle = ""; dDept = ""; dLevel = ""; dHeadcount = 1
        dLocation = ""; dSalary = ""; dStatus = "招聘中"; dJD = ""
        hint = ""
    }

    private func pick(_ j: JobItem) {
        isNew = false
        selectedId = j.id
        dTitle = j.title; dDept = j.dept; dLevel = j.level; dHeadcount = j.headcount
        dLocation = j.location; dSalary = j.salary; dStatus = j.status; dJD = j.jd
        hint = ""
    }

    private func save() {
        let title = dTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { hint = "岗位名称不能为空"; return }
        var j = selected ?? JobItem()
        j.title = title
        j.dept = dDept.trimmingCharacters(in: .whitespaces)
        j.level = dLevel.trimmingCharacters(in: .whitespaces)
        j.headcount = max(1, dHeadcount)
        j.location = dLocation.trimmingCharacters(in: .whitespaces)
        j.salary = dSalary.trimmingCharacters(in: .whitespaces)
        j.status = dStatus
        j.jd = dJD.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = store.saveJob(j)
        selectedId = id
        isNew = false
        hint = "✅ 已保存"
    }
}
