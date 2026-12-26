import SwiftUI
import AppKit

// 候选人详情面板（v3「Atmosphere」）：资料字段网格、简历正文与附件、AI 初筛结论、面试沟通与复盘。
// 数据来源：CandidatesView 的草稿状态（@State）与 Store 里的附件 / 岗位关联 / 评估结果。
// 维护注意：这里只放视图与小组件，动作函数都在 CandidatesAgent.swift；两个文件共用同一份 @State，
//          所以状态从 private 改成 internal（模块内可见），存储与刷新语义没有任何变化。

extension CandidatesView {

    // MARK: - 入口（设计稿 .detail-pane：padding 18/22 + 16 间距）

    var detailEditor: some View {
        VStack(alignment: .leading, spacing: 16) {
            detailTop
            detailInfoGrid
            jobLinksRow
            resumeSection
            attachmentsSection
            aiSection
            interviewSection
            noteSection
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 顶部：头像 + 姓名 / 摘要 + 操作

    private var detailTop: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(avatarInitial)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(V3Color.brand)
                .frame(width: 48, height: 48)
                .background(V3Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(displayTitle)
                    .font(V3Font.h2)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Text(metaLine)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                V3Button("保存", kind: .secondary) { _ = saveDraft() }

                Menu {
                    ForEach(statuses, id: \.self) { s in
                        Button {
                            advanceStatus(s)
                        } label: {
                            if s == dStatus { Label(s, systemImage: "checkmark") } else { Text(s) }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("推进状态")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(V3Color.text)
                    .padding(.horizontal, 14)
                    .frame(height: V3Metric.controlHeight)
                    .background {
                        RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                            .fill(Color.white.opacity(0.70))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                            .strokeBorder(V3Color.line, lineWidth: 1)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("推进候选人状态（待筛选 / 已面试 / 合格 / 不合格 / 录取 / 备用）")

                V3Button(aiBusy ? "评估中…" : "AI 初筛", kind: .primary) {
                    Task { await screen() }
                }
                .disabled(aiBusy || selectedJobId == 0 || dResume.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(aiBusy || selectedJobId == 0 || dResume.trimmingCharacters(in: .whitespaces).isEmpty ? 0.55 : 1)
                .help(selectedJobId == 0
                      ? "先在下方「关联岗位」里选一个岗位，AI 按该岗位的 JD 评估"
                      : "按「\(store.job(selectedJobId)?.title ?? "")」的岗位要求评估这份简历")

                V3IconButton("trash") {
                    if let id = selected?.id {
                        store.deleteCandidate(id)
                        selectedId = 0
                        isNew = false
                    }
                }
                .disabled(selected == nil)
                .opacity(selected == nil ? 0.45 : 1)
                .help("删除这位候选人及其附件")
            }
        }
    }

    private var displayTitle: String {
        if isNew { return "新建候选人" }
        let n = dName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "未命名" : n
    }

    private var avatarInitial: String {
        if isNew { return "新" }
        let n = dName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "?" : String(n.prefix(1))
    }

    private var metaLine: String {
        var parts: [String] = []
        let p = dPosition.trimmingCharacters(in: .whitespacesAndNewlines)
        if !p.isEmpty { parts.append(p) }
        let y = dYears.trimmingCharacters(in: .whitespacesAndNewlines)
        if !y.isEmpty { parts.append("\(y) 年经验") }
        let s = dSource.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty { parts.append(s) }
        return parts.isEmpty ? "未填写资料" : parts.joined(separator: " · ")
    }

    /// 推进状态：草稿状态与库内状态同步更新（列表上下文菜单同样走库内更新）。
    func advanceStatus(_ s: String) {
        dStatus = s
        if selectedId > 0, selected != nil { store.setCandidateStatus(selectedId, s) }
    }

    // MARK: - 资料网格（设计稿 .detail-grid：3 列 / 14×16 内边距 / 白 55% 底）

    private var detailInfoGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 10) {
                RecruitFieldCell("姓名") {
                    TextField("必填", text: $dName).recruitPlainField()
                }
                RecruitFieldCell("应聘岗位") {
                    TextField("如：后端开发", text: $dPosition).recruitPlainField()
                }
                RecruitFieldCell("来源渠道") {
                    sourceMenu
                }
                RecruitFieldCell("手机号") {
                    TextField("", text: $dPhone).recruitPlainField()
                }
                RecruitFieldCell("邮箱") {
                    TextField("", text: $dEmail).recruitPlainField()
                }
                RecruitFieldCell("工作年限") {
                    TextField("如：5", text: $dYears).recruitPlainField()
                }
                RecruitFieldCell("期望薪资") {
                    TextField("如：25K", text: $dExpect).recruitPlainField()
                }
                RecruitFieldCell("当前状态") {
                    V3Tag(dStatus, tone: Self.v3TagTone(dStatus))
                }
                RecruitFieldCell("面试时间") {
                    WBDateField(text: $dInterview, mode: .dateTime, placeholder: "选择日期与时间", height: 28)
                }
            }
            HStack(alignment: .top, spacing: 18) {
                RecruitFieldCell("标签（逗号分隔，用于分类检索）") {
                    TextField("如：Java, 高并发, 有管理经验", text: $dTags).recruitPlainField()
                }
                RecruitFieldCell("评分") {
                    HStack(spacing: 4) {
                        ForEach(1...5, id: \.self) { i in
                            Button {
                                dRating = (dRating == i) ? 0 : i
                            } label: {
                                Image(systemName: i <= dRating ? "star.fill" : "star")
                                    .font(.system(size: 12))
                                    .foregroundStyle(i <= dRating ? V3Color.warning : V3Color.textFaint)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 20)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1)
        }
    }

    private var gridColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 18, alignment: .leading),
            GridItem(.flexible(), spacing: 18, alignment: .leading),
            GridItem(.flexible(), spacing: 18, alignment: .leading)
        ]
    }

    private var sourceMenu: some View {
        Menu {
            Button("未填") { dSource = "" }
            Divider()
            ForEach(sources, id: \.self) { s in
                Button(s) { dSource = s }
            }
        } label: {
            HStack(spacing: 5) {
                Text(dSource.isEmpty ? "未填" : dSource)
                    .font(V3Font.labelStrong)
                    .foregroundStyle(dSource.isEmpty ? V3Color.text3 : V3Color.text)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(V3Color.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 关联岗位（AI 按岗位 JD 评估，一份简历可关联多个岗位）

    private var jobLinksRow: some View {
        let linked = selected.map { store.jobs(for: $0.id) } ?? []
        return HStack(spacing: 6) {
            Text("关联岗位")
                .font(.system(size: 10.5))
                .foregroundStyle(V3Color.text3)
                .fixedSize()
            if linked.isEmpty {
                Text("未关联岗位")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3.opacity(0.75))
                    .fixedSize()
            }
            ForEach(linked) { j in
                jobChip(j, active: selectedJobId == j.id)
            }
            Menu {
                let linkedIds = Set(linked.map { $0.id })
                let available = store.jobs.filter { !linkedIds.contains($0.id) }
                if available.isEmpty {
                    Text(store.jobs.isEmpty ? "还没有岗位，先到「招聘岗位」里新建" : "所有岗位都已关联")
                } else {
                    ForEach(available) { j in
                        Button(j.title + (j.isOpen ? "" : "（\(j.status)）")) { linkJob(j) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 10, weight: .semibold))
                    Text("关联")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(V3Color.brand)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(V3Color.brandSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("把这份简历关联到招聘岗位；AI 按所选岗位的 JD 评估")
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func jobChip(_ j: JobItem, active: Bool) -> some View {
        let hasReport = selectedId > 0 && store.screen(candidateId: selectedId, jobId: j.id) != nil
        return Button { switchJob(j) } label: {
            HStack(spacing: 4) {
                Text(j.title)
                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                    .lineLimit(1)
                if hasReport {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 9))
                }
            }
            .foregroundStyle(active ? V3Color.brand : V3Color.text2)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(active ? V3Color.brandSoft : Color.white.opacity(0.70),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(active ? V3Color.brandLine : V3Color.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(hasReport ? "已有该岗位的评估结论" : "尚未按该岗位评估")
        .contextMenu {
            Button("取消关联该岗位", role: .destructive) { unlinkJob(j) }
        }
    }

    // MARK: - 简历正文（设计稿 .detail-sec + .box）

    private var resumeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RecruitSectionHeader("简历正文") {
                Text("\(dResume.count) 字")
                    .font(V3Font.microRegular)
                    .foregroundStyle(V3Color.text3)
            }
            RecruitBox {
                ZStack(alignment: .topLeading) {
                    if dResume.isEmpty {
                        Text("粘贴简历正文，或从附件解析后自动填入…")
                            .font(.system(size: 13))
                            .foregroundStyle(V3Color.textFaint)
                            .padding(.top, 2)
                            .padding(.leading, 2)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $dResume)
                        .font(.system(size: 13))
                        .foregroundStyle(V3Color.text2)
                        .scrollContentBackground(.hidden)
                        .frame(height: 140)
                }
            }
        }
    }

    // MARK: - 简历附件（PDF / Word / 图片，原件存本机数据目录）

    private var attachmentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RecruitSectionHeader("简历附件") {
                HStack(spacing: 8) {
                    if busyParsing {
                        ProgressView().controlSize(.small)
                    }
                    if !parseHint.isEmpty {
                        Text(parseHint)
                            .font(V3Font.microRegular)
                            .foregroundStyle(V3Color.text3)
                            .lineLimit(1)
                    }
                    V3Button("添加附件", systemName: "paperclip", kind: .mini) { pickFile() }
                }
            }
            RecruitBox {
                VStack(alignment: .leading, spacing: 8) {
                    if let sid = selected?.id {
                        let files = store.files(of: sid)
                        if files.isEmpty {
                            Text("还没有附件，点右侧「添加附件」或直接把文件拖到这里")
                                .font(V3Font.caption)
                                .foregroundStyle(V3Color.text3)
                        }
                        ForEach(files) { f in
                            HStack(spacing: 8) {
                                Image(systemName: icon(for: f.kind))
                                    .font(.system(size: 11))
                                    .foregroundStyle(V3Color.brand)
                                    .frame(width: 16)
                                Text(f.fileName)
                                    .font(V3Font.caption)
                                    .foregroundStyle(V3Color.text)
                                    .lineLimit(1)
                                Text(ResumeStore.sizeText(f.size))
                                    .font(V3Font.microRegular)
                                    .foregroundStyle(V3Color.text3)
                                Spacer(minLength: 0)
                                attachmentLink("打开") { NSWorkspace.shared.open(ResumeStore.shared.url(of: f)) }
                                attachmentLink("解析") { parse(file: f) }
                                Button("移除") { store.deleteCandidateFile(f.id) }
                                    .buttonStyle(.plain)
                                    .font(V3Font.caption)
                                    .foregroundStyle(V3Color.danger)
                            }
                        }
                    } else {
                        Text("先保存候选人，之后即可添加附件")
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.text3)
                    }
                }
            }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        if let url { Task { @MainActor in attach(url, jobId: jobFilterId > 0 ? jobFilterId : nil) } }
                    }
                }
                return true
            }
        }
    }

    private func attachmentLink(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.brand)
        }
        .buttonStyle(.plain)
    }

    // MARK: - AI 初筛结论（设计稿 .detail-sec + .ai-note）

    private var currentScreen: CandidateScreen? {
        guard selectedId > 0, selectedJobId > 0 else { return nil }
        return store.screen(candidateId: selectedId, jobId: selectedJobId)
    }

    private var aiSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RecruitSectionHeader("AI 初筛结论") {
                HStack(spacing: 8) {
                    if let s = currentScreen, !s.verdict.isEmpty {
                        V3Tag(s.verdict, tone: verdictTone(s.verdict))
                    }
                    if let s = currentScreen, s.score > 0 {
                        Text("匹配度 \(s.score)")
                            .font(V3Font.micro)
                            .foregroundStyle(V3Color.text3)
                    }
                    if !aiResult.isEmpty {
                        V3LinkButton("复制到面试评价") { dNote = aiResult }
                            .help("把初筛结论复制到下方的「面试评价 / 备注」")
                        V3LinkButton("重新评估") { Task { await screen() } }
                            .disabled(aiBusy || selectedJobId == 0)
                            .help("按当前岗位重新评估")
                    }
                }
            }

            HStack(spacing: 8) {
                Text("岗位要求")
                    .font(.system(size: 10.5))
                    .foregroundStyle(V3Color.text3)
                    .fixedSize()
                TextField("AI 初筛时的对照标准，可留空", text: $requirement)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(V3Color.text2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(V3Color.line, lineWidth: 1)
            }

            if aiResult.isEmpty {
                if aiBusy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在按岗位要求评估…")
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.text3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                } else {
                    RecruitNote(text: "✦ 尚未初筛。点右上角「AI 初筛」按当前岗位要求评估，结论仅作参考，需人工复核。")
                }
            } else {
                RecruitBox {
                    MarkdownView(text: aiResult, size: 13)
                }
            }

            if !aiHint.isEmpty {
                Text(aiHint)
                    .font(V3Font.caption)
                    .foregroundStyle(aiHint.hasPrefix("✅") ? V3Color.success : V3Color.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func verdictTone(_ verdict: String) -> V3Tag.Tone {
        if verdict == "不通过" { return .high }
        if verdict == "进入面试" || verdict == "通过" { return .done }
        return .todo
    }

    // MARK: - 面试沟通（生成问题 → 一键导入 → 记回答 → 复盘）

    private var interviewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RecruitSectionHeader("面试沟通") {
                HStack(spacing: 8) {
                    if !qaItems.isEmpty {
                        Text("已记录 \(qaItems.filter { $0.answered }.count)/\(qaItems.count)")
                            .font(V3Font.microRegular)
                            .foregroundStyle(V3Color.text3)
                    }
                    if !qDraft.isEmpty, !qBusy {
                        V3Button("一键添加", systemName: "arrow.down.doc", kind: .mini) { addParsedQuestions() }
                            .help("把上面生成的问题全部导入下面的问答记录，逐条对照着问")
                    }
                    let canGen = !(qBusy || selectedJobId == 0 || dResume.trimmingCharacters(in: .whitespaces).isEmpty)
                    let canReview = !(reviewBusy || selectedJobId == 0 || qaItems.filter { $0.answered }.isEmpty)
                    V3Button("生成面试问题", kind: .mini) { Task { await genQuestions() } }
                        .disabled(!canGen)
                        .opacity(canGen ? 1 : 0.45)
                        .help(selectedJobId == 0 ? "先选岗位" : "按岗位要求、简历与初筛结论生成 6-10 个可直接照着问的问题")
                    V3Button("新增问答", systemName: "plus", kind: .mini) { addBlankQA() }
                        .disabled(selectedJobId == 0)
                        .opacity(selectedJobId == 0 ? 0.45 : 1)
                    V3Button(reviewBusy ? "复盘中…" : "AI 面试复盘", kind: .mini) { reviewInterview() }
                        .disabled(!canReview)
                        .opacity(canReview ? 1 : 0.45)
                        .help("面试结束后，让 AI 结合问答记录给出复盘结论")
                }
            }

            Text(interviewContextHint)
                .font(V3Font.microRegular)
                .foregroundStyle(V3Color.text3)
                .lineLimit(1)

            if !qHint.isEmpty {
                Text(qHint)
                    .font(V3Font.caption)
                    .foregroundStyle(qHint.hasPrefix("✅") ? V3Color.success : V3Color.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if qBusy {
                RecruitBox {
                    Text(qDraft.isEmpty ? "正在准备问题…" : qDraft)
                        .font(V3Font.body)
                        .foregroundStyle(V3Color.text2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if !qDraft.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("共 \(Self.parseQuestions(qDraft).count) 个问题")
                            .font(V3Font.microRegular)
                            .foregroundStyle(V3Color.text3)
                        Spacer(minLength: 0)
                        V3LinkButton("清空") {
                            clearQDraft()
                            qDraft = ""
                            qHint = ""
                        }
                    }
                    RecruitBox {
                        MarkdownView(text: qDraft, size: 13)
                    }
                }
            } else if qaItems.isEmpty {
                RecruitBox {
                    Text("待生成面试问题。AI 生成后一键导入，可现场记录回答并做面试复盘。")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            ForEach(Array(qaItems.enumerated()), id: \.element.id) { pair in
                qaRow(pair.offset)
            }

            if !reviewHint.isEmpty {
                Text(reviewHint)
                    .font(V3Font.caption)
                    .foregroundStyle(reviewHint.hasPrefix("✅") ? V3Color.success : V3Color.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 面试复盘结论（不覆盖初筛）
            if !reviewReport.isEmpty || reviewBusy {
                VStack(alignment: .leading, spacing: 8) {
                    RecruitSectionHeader("AI 面试复盘") {
                        HStack(spacing: 8) {
                            V3LinkButton("复制到面试评价") { dNote = reviewReport }
                            V3LinkButton("设为已面试") {
                                advanceStatus("已面试")
                            }
                        }
                    }
                    RecruitBox {
                        if reviewBusy, reviewReport.isEmpty {
                            Text("正在结合面试记录复盘…")
                                .font(V3Font.body)
                                .foregroundStyle(V3Color.text3)
                        } else if reviewBusy {
                            Text(reviewReport)
                                .font(V3Font.body)
                                .foregroundStyle(V3Color.text2)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            MarkdownView(text: reviewReport, size: 13)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private var interviewContextHint: String {
        if selectedJobId > 0 {
            return "按「\(store.job(selectedJobId)?.title ?? "")」的要求与初筛结论设计问题"
        }
        return "先在「关联岗位」里选一个岗位，AI 才能按岗位要求设计问题"
    }

    // MARK: - 面试评价 / 备注

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RecruitSectionHeader("面试评价 / 备注")
            RecruitBox {
                ZStack(alignment: .topLeading) {
                    if dNote.isEmpty {
                        Text("记录面试评价与备注…")
                            .font(.system(size: 13))
                            .foregroundStyle(V3Color.textFaint)
                            .padding(.top, 2)
                            .padding(.leading, 2)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $dNote)
                        .font(.system(size: 13))
                        .foregroundStyle(V3Color.text2)
                        .scrollContentBackground(.hidden)
                        .frame(height: 80)
                }
            }
        }
    }

    // MARK: - 组件

    func count(of status: String) -> Int {
        store.candidates.filter { $0.status == status }.count
    }

    /// 一条问答：问题（可直接照着念）+ 考察点提示 + 候选人回答
    @ViewBuilder
    func qaRow(_ idx: Int) -> some View {
        if idx < qaItems.count {
            let hint = qaItems[idx].hint
            let answered = qaItems[idx].answered
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    Text("Q\(idx + 1)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(V3Color.brand)
                        .frame(width: 24, alignment: .leading)
                        .padding(.top, 6)
                    TextField("想问的问题", text: qaBinding(idx, \.question))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(V3Color.text)
                    Button(role: .destructive) { removeQA(at: idx) } label: {
                        Image(systemName: "trash").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(V3Color.textFaint)
                    .padding(.top, 4)
                    .help("删除这条问答")
                }
                if !hint.isEmpty {
                    Text(hint)
                        .font(V3Font.microRegular)
                        .foregroundStyle(V3Color.text3)
                        .padding(.leading, 32)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .top, spacing: 8) {
                    Text("A")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(answered ? V3Color.success : V3Color.textFaint)
                        .frame(width: 24, alignment: .leading)
                        .padding(.top, 6)
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: qaBinding(idx, \.answer))
                            .font(.system(size: 13))
                            .foregroundStyle(V3Color.text)
                            .scrollContentBackground(.hidden)
                            .frame(height: 62)
                            .padding(6)
                        if !answered {
                            Text("候选人怎么回答的…（先记关键词，复盘时 AI 会读这段）")
                                .font(V3Font.caption)
                                .foregroundStyle(V3Color.text3)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .allowsHitTesting(false)
                        }
                    }
                    .background(Color.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(V3Color.line, lineWidth: 1)
                    }
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.60), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(V3Color.line, lineWidth: 1)
            }
        }
    }

    func icon(for kind: String) -> String {
        switch kind {
        case "pdf": return "doc.richtext"
        case "doc": return "doc.text"
        case "image": return "photo"
        default: return "doc"
        }
    }

    /// 候选人状态 → v3 语义标签（待筛选琥珀 / 已面试蓝 / 合格绿 / 不合格红 / 录取品牌 / 备用中性）。
    static func v3TagTone(_ status: String) -> V3Tag.Tone {
        switch status {
        case "已面试": return .doing
        case "合格": return .done
        case "不合格": return .high
        case "录取": return .brand
        case "备用": return .neutral
        case "待筛选": return .todo
        default: return .neutral
        }
    }
}
