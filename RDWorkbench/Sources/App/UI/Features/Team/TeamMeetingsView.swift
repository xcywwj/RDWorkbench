import SwiftUI

// 会议纪要页（v3「Atmosphere」）：胶囊状态条 + 玻璃面板（300pt 会议列表 / 纪要编辑）。
// 数据来源：Store.meetings；实时转写用 SpeechTranscriber（系统 Speech 框架），整理走 AgentRunner。
// 维护注意：AI 整理是流式累写，回调里必须整体替换 draftMinutes，绝不能和已有内容拼接
//          （每次回调叠一层会指数膨胀）；生成中禁用编辑，避免和流式写入打架。
// 行动项：MeetingItem 没有独立的行动项字段，行动项从纪要正文的 Markdown 勾选项
//          （- [ ] / - [x]）解析；勾选直接改写正文对应行，点「保存修改」后落库。

// MARK: - 会议纪要

struct MeetingsView: View {
    @EnvironmentObject var store: Store
    @StateObject private var transcriber = SpeechTranscriber()
    @State private var selected: MeetingItem?
    @State private var draftTitle = ""
    @State private var draftAttendees = ""
    @State private var draftMinutes = ""
    @State private var draftDate = ""
    @State private var showForm = false
    @State private var aiBusy = false
    @State private var aiHint = ""
    @State private var minutesEditing = false   // 纪要内容：默认渲染 Markdown，点「编辑」才进纯文本

    /// 本月（按 meetDate 的 yyyy-MM 前缀）的会议数量。
    private var monthCount: Int {
        let prefix = String(DateUtil.today().prefix(7))
        return store.meetings.filter { $0.meetDate.hasPrefix(prefix) }.count
    }

    private var attendeeNames: [String] {
        draftAttendees
            .split(whereSeparator: { ",，、;；\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        V3Page {
            V3StatusRail {
                V3LeadPill("会议纪要")
                V3Pill("会议", count: "\(store.meetings.count)")
                V3Pill("本月", count: "\(monthCount)")
                Spacer(minLength: 8)
                V3Button(aiBusy ? "整理中…" : "✦ AI 整理纪要", kind: .secondary) {
                    Task { await tidyMinutes() }
                }
                .disabled(aiBusy || selected == nil)
                .opacity(aiBusy || selected == nil ? 0.55 : 1)
                .help("把当前会议的原始记录整理成规范纪要（流式写入编辑框，人工确认后再保存）")
                V3Button("+ 新建会议", kind: .primary) {
                    draftTitle = ""; draftAttendees = ""; draftMinutes = ""
                    draftDate = DateUtil.today() + " 10:00"
                    showForm = true
                }
            }

            V3Panel(fill: true) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        meetingList
                        Rectangle().fill(V3Color.line).frame(width: 1)
                        meetingDetail
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .sheet(isPresented: $showForm) { meetingFormSheet }
        .onAppear { syncSelectionAfterStoreChange() }
        .onChange(of: store.meetings) { _, _ in refreshSelectionAfterStoreChange() }
        .onChange(of: transcriber.transcript) { _, text in
            if !text.isEmpty { draftMinutes = text }
        }
    }

    // MARK: 选中态

    /// 首次进入 / 当前选中被删除：落到列表第一条。
    private func syncSelectionAfterStoreChange() {
        if let s = selected, let fresh = store.meetings.first(where: { $0.id == s.id }) {
            selected = fresh
            return
        }
        if let first = store.meetings.first {
            selected = first
            syncDraft(first)
        } else {
            selected = nil
        }
    }

    /// 库变化时只刷新 selected 的副本，不覆盖用户正在编辑的草稿。
    private func refreshSelectionAfterStoreChange() {
        if let s = selected, let fresh = store.meetings.first(where: { $0.id == s.id }) {
            selected = fresh
            return
        }
        syncSelectionAfterStoreChange()
    }

    private func syncDraft(_ m: MeetingItem) {
        draftTitle = m.title; draftAttendees = m.attendees; draftMinutes = m.minutes; draftDate = m.meetDate
        minutesEditing = false
        aiHint = ""
    }

    // MARK: 左：会议列表（设计稿 .list-pane，300pt）

    private var meetingList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 3) {
                if store.meetings.isEmpty {
                    V3EmptyHint(text: "还没有会议记录", detail: "点右上角「+ 新建会议」开始记录")
                        .padding(.top, 4)
                }
                ForEach(store.meetings) { m in
                    MeetingListRow(meeting: m, isSelected: selected?.id == m.id) {
                        selected = m
                        syncDraft(m)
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

    // MARK: 右：纪要详情（设计稿 .detail-pane）

    @ViewBuilder
    private var meetingDetail: some View {
        if selected != nil {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    detailTop
                    infoGrid
                    minutesSection
                    actionSection
                    if !aiHint.isEmpty {
                        Text(aiHint)
                            .font(V3Font.caption)
                            .foregroundStyle(aiHint.hasPrefix("✅") ? V3Color.success : V3Color.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading) {
                V3EmptyHint(text: "选择一场会议", detail: "左侧列表里点开任意一场，纪要可以在这里编辑。")
                Spacer(minLength: 0)
            }
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var detailTop: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(draftTitle.isEmpty ? "未命名会议" : draftTitle)
                    .font(V3Font.h2)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(2)
                Text(metaText)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                V3Button(minutesEditing ? "完成" : "编辑", kind: .secondary) {
                    minutesEditing.toggle()
                }
                .disabled(aiBusy)
                .help(minutesEditing ? "完成编辑，Markdown 渲染显示" : "编辑纪要正文（Markdown）")

                V3Button("保存修改", kind: .primary) { saveCurrent() }

                V3IconButton("trash") { deleteCurrent() }
                    .help("删除这场会议")
            }
        }
    }

    private var metaText: String {
        var parts: [String] = []
        parts.append(draftDate.trimmingCharacters(in: .whitespaces).isEmpty ? "未设置时间" : draftDate)
        if !attendeeNames.isEmpty {
            parts.append("参会 \(attendeeNames.count) 人")
        }
        return parts.joined(separator: " · ")
    }

    private func saveCurrent() {
        guard var m = selected else { return }
        m.title = draftTitle; m.attendees = draftAttendees; m.minutes = draftMinutes; m.meetDate = draftDate
        store.saveMeeting(m)
        selected = store.meetings.first { $0.id == m.id } ?? m
        aiHint = "✅ 已保存"
    }

    private func deleteCurrent() {
        guard let id = selected?.id else { return }
        store.deleteMeeting(id)
        selected = nil
        syncSelectionAfterStoreChange()
    }

    // MARK: 会议信息（主题 / 时间 / 参会人，均可直接改）

    private var infoGrid: some View {
        LazyVGrid(columns: [
            GridItem(.flexible(), spacing: 18, alignment: .leading),
            GridItem(.flexible(), spacing: 18, alignment: .leading),
            GridItem(.flexible(), spacing: 18, alignment: .leading)
        ], alignment: .leading, spacing: 12) {
            TeamFieldCell("会议主题") {
                TextField("会议主题", text: $draftTitle).teamPlainField()
            }
            TeamFieldCell("时间") {
                WBDateField(text: $draftDate, mode: .dateTime, placeholder: "选择日期与时间", height: 28)
            }
            TeamFieldCell("参会人") {
                TextField("用逗号分隔", text: $draftAttendees).teamPlainField()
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

    // MARK: 纪要（设计稿 .detail-sec + .box）

    private var minutesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TeamSectionHeader("纪要") {
                if minutesEditing {
                    Text("Markdown 纯文本编辑")
                        .font(V3Font.microRegular)
                        .foregroundStyle(V3Color.text3)
                }
            }
            TeamBox {
                if minutesEditing {
                    TextEditor(text: $draftMinutes)
                        .font(.system(size: 13))
                        .foregroundStyle(V3Color.text2)
                        .scrollContentBackground(.hidden)
                        .frame(height: 260)
                } else if draftMinutes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("暂无纪要：点右上角「编辑」直接粘贴原始记录，或新建会议时用「录音转写」边说边记，再点「AI 整理纪要」")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    MarkdownView(text: draftMinutes, size: 13)
                }
            }
        }
    }

    // MARK: 行动项（从纪要正文的 Markdown 勾选项解析；勾选改写正文对应行）

    @ViewBuilder
    private var actionSection: some View {
        let items = Self.parseActionItems(draftMinutes)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                TeamSectionHeader("行动项") {
                    Text("\(items.filter { !$0.done }.count) 项待跟进")
                        .font(V3Font.microRegular)
                        .foregroundStyle(V3Color.text3)
                }
                VStack(spacing: 8) {
                    ForEach(items) { item in
                        Button {
                            toggleAction(item)
                        } label: {
                            HStack(alignment: .center, spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(item.done ? V3Color.success : Color.white.opacity(0.60))
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .strokeBorder(item.done ? V3Color.success : V3Color.lineStrong, lineWidth: 1.5)
                                    if item.done {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .frame(width: 15, height: 15)

                                Text(item.text)
                                    .font(V3Font.label)
                                    .foregroundStyle(item.done ? V3Color.text3 : V3Color.text)
                                    .strikethrough(item.done, color: V3Color.text3)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Text(item.who.isEmpty ? "待分配" : item.who)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(V3Color.text3)
                                    .fixedSize()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color.white.opacity(0.60), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                                    .strokeBorder(V3Color.line, lineWidth: 1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("勾选后会改写纪要正文对应行，点「保存修改」后落库")
                    }
                }
            }
        }
    }

    private func toggleAction(_ item: MeetingCheckLine) {
        var lines = draftMinutes.components(separatedBy: "\n")
        guard item.lineIndex >= 0, item.lineIndex < lines.count else { return }
        let line = lines[item.lineIndex]
        guard let b = line.firstIndex(of: "["),
              let c = line[b...].firstIndex(of: "]") else { return }
        let mark = line[line.index(after: b)..<c]
        let isChecked = mark.lowercased() == "x"
        let trimmedMark = mark.trimmingCharacters(in: .whitespaces)
        guard isChecked || trimmedMark.isEmpty else { return }
        let newMark = item.done ? " " : "x"
        lines[item.lineIndex] = line.replacingCharacters(in: line.index(after: b)..<c, with: newMark)
        draftMinutes = lines.joined(separator: "\n")
    }

    /// 解析纪要正文里的 Markdown 勾选项：`- [ ] 事情 @负责人` / `- [x] 已办`。
    /// 只在正文确实写了勾选项时才有行动项（不臆造数据）。
    static func parseActionItems(_ text: String) -> [MeetingCheckLine] {
        var out: [MeetingCheckLine] = []
        let lines = text.components(separatedBy: "\n")
        for (i, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let b = line.firstIndex(of: "["),
                  let c = line[b...].firstIndex(of: "]") else { continue }
            let prefix = String(line[line.startIndex..<b]).trimmingCharacters(in: .whitespaces)
            if !prefix.isEmpty {
                let allowed = prefix.allSatisfy { "-*+.".contains($0) || $0.isNumber }
                guard allowed else { continue }
            }
            let mark = String(line[line.index(after: b)..<c]).trimmingCharacters(in: .whitespaces).lowercased()
            let done: Bool
            if mark == "x" { done = true } else if mark.isEmpty { done = false } else { continue }

            var body = String(line[line.index(after: c)...]).trimmingCharacters(in: .whitespaces)
            var who = ""
            if let at = body.lastIndex(of: "@") {
                let rest = body[body.index(after: at)...].trimmingCharacters(in: .whitespaces)
                let cleaned = rest.trimmingCharacters(in: CharacterSet(charactersIn: "，,。.;；"))
                if !cleaned.isEmpty, cleaned.count <= 20 {
                    who = cleaned
                    body = String(body[..<at]).trimmingCharacters(in: .whitespaces)
                }
            }
            body = body.replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }
            out.append(MeetingCheckLine(id: i, lineIndex: i, text: body, who: who, done: done))
        }
        return out
    }

    // MARK: 新建会议弹窗（沿用旧表单样式）

    private var meetingFormSheet: some View {
        VStack(spacing: 0) {
            Text("新建会议").font(DSFont.h3).frame(maxWidth: .infinity, alignment: .leading).padding(20)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                FormRow("会议标题") { TextField("", text: $draftTitle).wbTextField() }
                FormRow("时间") { WBDateField(text: $draftDate, mode: .dateTime, placeholder: "选择日期与时间") }
                FormRow("参会人") { TextField("用逗号分隔", text: $draftAttendees).wbTextField() }
                FormRowVertical("纪要内容（可点击「录音转写」，边开会说边转文字）") {
                    TextEditor(text: $draftMinutes).font(.system(size: 13)).frame(minHeight: 300)
                        .dsTextArea()
                }
                // 录音转文字（系统 Speech 框架，免费、支持中文）
                HStack(spacing: 10) {
                    if transcriber.isRecording {
                        Button {
                            transcriber.toggle()
                        } label: {
                            Label("停止录音", systemImage: "stop.circle.fill")
                        }
                        .buttonStyle(.dsPrimary)
                        Circle().fill(DSColor.danger).frame(width: 7, height: 7)
                    } else {
                        Button {
                            transcriber.toggle()
                        } label: {
                            Label("录音转写", systemImage: "mic.circle")
                        }
                        .buttonStyle(.dsSecondary)
                    }
                    Text(transcriber.status.isEmpty
                         ? "点「录音转写」开始，边开会说边转文字（首次使用会弹麦克风和语音识别授权，允许即可）"
                         : transcriber.status)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textTertiary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .padding(20)
            Divider()
            HStack {
                Button("取消") {
                    showForm = false
                    if let s = selected { syncDraft(s) }
                }
                .buttonStyle(.dsSecondary).keyboardShortcut(.cancelAction)
                Spacer()
                Button("保存") { saveNewMeeting() }
                    .buttonStyle(.dsPrimary)
            }
            .padding(20)
        }
        .frame(minWidth: 820, minHeight: 660)
        .background(DSColor.surface)
        .onAppear { transcriber.reset() }
    }

    private func saveNewMeeting() {
        let title = draftTitle.isEmpty ? "未命名会议" : draftTitle
        let item = MeetingItem(title: title, meetDate: draftDate, attendees: draftAttendees, minutes: draftMinutes)
        store.saveMeeting(item)
        showForm = false
        if let saved = store.meetings.first(where: {
            $0.title == item.title && $0.meetDate == item.meetDate
                && $0.attendees == item.attendees && $0.minutes == item.minutes
        }) {
            selected = saved
            syncDraft(saved)
        } else if let first = store.meetings.first {
            selected = first
            syncDraft(first)
        } else {
            selected = nil
        }
    }

    /// 调用「会议纪要」Agent，把原始记录整理成规范纪要（流式替换编辑框，人工确认后再保存）
    private func tidyMinutes() async {
        guard let m = selected else { return }
        aiBusy = true
        minutesEditing = false   // 流式写入渲染视图，编辑态会被覆盖
        aiHint = "正在调用会议纪要 Agent…"
        let context = """
        会议主题：\(draftTitle.isEmpty ? m.title : draftTitle)
        会议时间：\(draftDate.isEmpty ? m.meetDate : draftDate)
        参会人：\(draftAttendees)
        原始记录：
        \(draftMinutes)
        """
        do {
            // 注意：partial 是累计文本，必须直接赋值替换。
            // 不能在这里和 draftMinutes 拼接——每次回调叠一层会指数膨胀（死循环嵌套），
            // 且下次整理会把上次的拼接结果当输入，越滚越大。
            _ = try await AgentRunner.streamInto(slug: "meeting-minutes", context: context, input: "", store: store,
                                                 onText: { partial in draftMinutes = partial })
            aiHint = "✅ 已整理完成，请核对后点保存（改错了可 ⌘Z 撤回）"
            aiBusy = false
        } catch {
            aiHint = "运行失败：\(error.localizedDescription)"; aiBusy = false
        }
    }
}

// MARK: - 行动项行模型

/// 会议纪要正文里的一条 Markdown 勾选项（lineIndex 指向 draftMinutes 的原始行）。
struct MeetingCheckLine: Identifiable {
    let id: Int
    let lineIndex: Int
    let text: String
    let who: String
    let done: Bool
}

// MARK: - 左侧会议行

private struct MeetingListRow: View {
    let meeting: MeetingItem
    let isSelected: Bool
    let action: () -> Void

    @State private var hovering = false

    private var attendeeCount: Int {
        meeting.attendees
            .split(whereSeparator: { ",，、;；\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .count
    }

    private var subline: String {
        var parts: [String] = []
        let d = TeamDateText.short(meeting.meetDate, withTime: true)
        if !d.isEmpty { parts.append(d) }
        if attendeeCount > 0 { parts.append("参会 \(attendeeCount) 人") }
        let actions = MeetingsView.parseActionItems(meeting.minutes)
        let pending = actions.filter { !$0.done }.count
        if pending > 0 {
            parts.append("\(pending) 项行动待跟进")
        } else if meeting.minutes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("待整理")
        } else {
            parts.append("已记录纪要")
        }
        return parts.joined(separator: " · ")
    }

    private var dayText: String {
        let d = TeamDateText.day(meeting.meetDate)
        return d.isEmpty ? "会" : d
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(dayText)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(V3Color.brand)
                .frame(width: 32, height: 32)
                .background(V3Color.brand.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title.isEmpty ? "未命名会议" : meeting.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Text(subline)
                    .font(.system(size: 10.5))
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .fill(isSelected ? V3Color.surface : (hovering ? Color.white.opacity(0.75) : Color.clear))
                .shadow(color: isSelected ? V3Color.shadowTask : .clear, radius: 4, x: 0, y: 2)
        }
        .contentShape(Rectangle())
        .onTapGesture { action() }
        .onHover { hovering = $0 }
    }
}
