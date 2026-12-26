import SwiftUI

// 谈话详情编辑区：v3「Atmosphere」—— 两列表单网格 + AI 沟通方案卡 + 沟通点 / 摘要 / 复盘 / 建议。
// 数据来源：TalksView 的草稿状态（@State）、Store.members 与 transcriber 的实时转写。
// 维护注意：AI 方案 / 复盘 / 建议都用 Markdown 渲染视图承接流式文本；编辑态与流式写入互斥，
//          由 adviceEditing 等开关控制。拆文件后共享状态改为 internal（模块内可见，语义不变）。
// 布局口径：CSS .form-grid（两列 gap 14 padding 18）、.field、.chip、.ai-box。

extension TalksView {

    // MARK: 详情编辑区

    var detailEditor: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // 首屏：与视觉稿 .form-grid 一致的字段顺序（成员/时间 → 类型 → 情绪 → 目的 → AI 方案 → 操作）
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        v3Field("谈话成员") { memberMenu }
                        v3Field("谈话时间") {
                            WBDateField(text: $draftDate, mode: .dateTime,
                                        placeholder: "选择日期与时间", height: 34)
                        }
                    }
                    GridRow {
                        v3Field("谈话类型") {
                            v3ChipRow(draftCategory, items: categories) { draftCategory = $0 }
                        }
                        .gridCellColumns(2)
                    }
                    GridRow {
                        v3Field("情绪状态") {
                            v3ChipRow(draftMood, items: moods) { draftMood = $0 }
                        }
                        .gridCellColumns(2)
                    }
                    GridRow {
                        goalField.gridCellColumns(2)
                    }
                    GridRow {
                        aiPlanBox.gridCellColumns(2)
                    }
                    GridRow {
                        actionRow.gridCellColumns(2)
                    }
                }

                Rectangle().fill(V3Color.line).frame(height: 1)

                moreFields
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: 首屏字段

    private var memberMenu: some View {
        Menu {
            Button("未关联") { draftMemberId = 0 }
            Divider()
            ForEach(store.members) { m in
                Button(m.name) { draftMemberId = m.id }
            }
        } label: {
            HStack(spacing: 6) {
                Text(draftMemberName)
                    .font(V3Font.label)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(V3Color.text3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .modifier(V3InputBox())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var draftMemberName: String {
        if draftMemberId == 0 { return "未关联" }
        return store.members.first { $0.id == draftMemberId }?.name ?? "未关联"
    }

    private var goalField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("沟通目的 · 这次为什么谈")
                    .font(V3Font.captionStrong)
                    .foregroundStyle(V3Color.text2)
                Spacer(minLength: 0)
                // 常见由头：保留原有的一键插入（收进紧凑菜单，首屏仍与视觉稿一致）
                Menu {
                    ForEach(["项目进展", "排期延期", "工作习惯", "个人状态", "生活作息", "绩效反馈", "职业发展", "冲突协调"], id: \.self) { tag in
                        Button(tag) { insertGoal(tag) }
                    }
                } label: {
                    Text("常见由头")
                        .font(V3Font.microRegular)
                        .foregroundStyle(V3Color.brand)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            goalEditor
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var goalEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $draftGoal)
                    .font(V3Font.label)
                    .foregroundStyle(V3Color.text)
                    .scrollContentBackground(.hidden)
                    .frame(height: 88)
                    .padding(6)
                if draftGoal.isEmpty {
                    Text("例：上周迭代连续延期两次，想跟他确认排期是怎么拍的、卡在哪；顺带聊他连着加班到十一点这件事")
                        .font(V3Font.label)
                        .foregroundStyle(V3Color.textFaint)
                        .lineLimit(3)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1))

            if !planHint.isEmpty {
                Text(planHint)
                    .font(V3Font.microRegular)
                    .foregroundStyle(planHint.hasPrefix("✅") ? V3Color.success : V3Color.warning)
                    .lineLimit(2)
            }
        }
    }

    // MARK: AI 沟通方案（CSS .ai-box）

    private var aiPlanBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("AI 沟通方案")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(V3Color.brand)
                Spacer(minLength: 8)
                V3Button(planBusy ? "生成中…" : (draftPlan.isEmpty ? "生成方案" : "重新生成"),
                         kind: .secondary) {
                    Task { await preparePlan() }
                }
                .disabled(planBusy)
            }

            Text("AI 生成内容供参考，确认无误后点「保存修改」写入谈话记录。")
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(V3Color.neutralBg, in: RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous))

            Group {
                if draftPlan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(planBusy ? "正在准备沟通方案…" : "填写上方「沟通目的」后点「生成方案」，AI 会给出本次目标、沟通点、开场话术与成效判断")
                        .font(V3Font.label)
                        .foregroundStyle(V3Color.text3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    // 生成中也用渲染视图（流式实时排版），避免中途闪原文本
                    MarkdownView(text: draftPlan)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(V3Color.brand.opacity(0.045), in: RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
            .strokeBorder(V3Color.brand.opacity(0.22), lineWidth: 1))
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            V3Button("取消", kind: .secondary) { cancelDraft() }
            V3Button("保存修改", kind: .primary) { saveDraft() }
        }
    }

    // MARK: 首屏以下：原有字段与 AI 复盘 / 建议 / 删除（全部保留）

    private var moreFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow {
                    v3Field("谈话地点") {
                        v3TextField("办公室 / 线上", text: $draftPlace)
                    }
                    v3Field("参与人员") {
                        v3TextField("例如：直属上级、HRBP", text: $draftParticipants)
                    }
                }
                GridRow {
                    v3Field("沟通状态") { statusChips }
                        .gridCellColumns(2)
                }
            }

            pointListSection
            summarySection
            reviewSection
            adviceSection

            HStack(spacing: 10) {
                if !aiHint.isEmpty {
                    Text(aiHint)
                        .font(V3Font.caption)
                        .foregroundStyle(aiHint.hasPrefix("✅") ? V3Color.success : V3Color.warning)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let id = selected?.id {
                    Button {
                        store.deleteTalk(id)
                        selectedId = 0
                    } label: {
                        Text("删除这条谈话")
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.danger)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 沟通点清单

    private var pointListSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("沟通点清单")
                    .font(V3Font.captionStrong)
                    .foregroundStyle(V3Color.text2)
                if !draftPoints.isEmpty {
                    Text("已确认 \(draftPoints.filter { $0.done }.count)/\(draftPoints.count)")
                        .font(V3Font.microRegular)
                        .foregroundStyle(V3Color.text3)
                }
                Spacer(minLength: 0)
                Button { draftPoints.append(TalkPoint(text: "")) } label: {
                    Label("加一条", systemImage: "plus")
                        .font(V3Font.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(V3Color.brand)
            }
            if draftPoints.isEmpty {
                Text("生成沟通方案后会自动提取；也可以自己加。谈的时候勾掉已确认的，复盘时 AI 会读这些结果。")
                    .font(V3Font.microRegular)
                    .foregroundStyle(V3Color.text3)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(draftPoints.enumerated()), id: \.element.id) { pair in
                        HStack(alignment: .top, spacing: 8) {
                            Button { togglePoint(pair.offset) } label: {
                                Image(systemName: draftPoints[pair.offset].done ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundStyle(draftPoints[pair.offset].done ? V3Color.success : V3Color.textFaint)
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                            TextField("沟通点", text: $draftPoints[pair.offset].text)
                                .textFieldStyle(.plain)
                                .font(V3Font.label)
                                .foregroundStyle(draftPoints[pair.offset].done ? V3Color.text3 : V3Color.text)
                                .strikethrough(draftPoints[pair.offset].done, color: V3Color.textFaint)
                            Button { draftPoints.remove(at: pair.offset) } label: {
                                Image(systemName: "xmark").font(.system(size: 9))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(V3Color.text3)
                            .padding(.top, 4)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .strokeBorder(V3Color.line, lineWidth: 1))
            }
        }
    }

    // MARK: 谈话摘要 + 录音转写

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("谈话摘要")
                    .font(V3Font.captionStrong)
                    .foregroundStyle(V3Color.text2)
                if transcriber.isRecording {
                    HStack(spacing: 5) {
                        Circle().fill(V3Color.danger).frame(width: 6, height: 6)
                        Text("录音中 · \(transcriber.transcript.count) 字")
                            .font(V3Font.microRegular)
                            .foregroundStyle(V3Color.danger)
                    }
                }
                Spacer(minLength: 0)
                Text(transcriber.status)
                    .font(V3Font.microRegular)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
                Button { transcriber.toggle() } label: {
                    Label(transcriber.isRecording ? "停止录音" : "录音转写",
                          systemImage: transcriber.isRecording ? "stop.circle.fill" : "mic.circle")
                        .font(V3Font.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(transcriber.isRecording ? V3Color.danger : V3Color.brand)
                Button(summaryEditing ? "完成" : "编辑") { summaryEditing.toggle() }
                    .buttonStyle(.plain)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.brand)
            }
            if summaryEditing {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $draftSummary)
                        .font(V3Font.label)
                        .foregroundStyle(V3Color.text)
                        .scrollContentBackground(.hidden)
                        .frame(height: 96)
                        .padding(6)
                    if draftSummary.isEmpty {
                        Text("把这次谈话的关键内容记下来，或点「录音转写」自动填入…")
                            .font(V3Font.label)
                            .foregroundStyle(V3Color.textFaint)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }
                .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .strokeBorder(V3Color.line, lineWidth: 1))
            } else if draftSummary.isEmpty {
                Text("把这次谈话的关键内容记下来，或点「录音转写」自动填入…")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous))
            } else {
                MarkdownView(text: draftSummary)
                    .padding(12)
                    .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous)
                        .strokeBorder(V3Color.line, lineWidth: 1))
            }
        }
    }

    // MARK: ② 谈完复盘：对照事前沟通点，判断这次谈得怎么样

    private var reviewSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("AI 复盘 · 这次谈得怎么样")
                    .font(V3Font.captionStrong)
                    .foregroundStyle(V3Color.text2)
                if !reviewHint.isEmpty {
                    Text(reviewHint)
                        .font(V3Font.microRegular)
                        .foregroundStyle(reviewHint.hasPrefix("✅") ? V3Color.success : V3Color.warning)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if draftStatus == "待沟通", !reviewBusy {
                    Button("标记为已沟通") {
                        draftStatus = "已沟通"
                        saveDraft(silent: true)
                    }
                    .buttonStyle(.plain)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.brand)
                }
                V3Button(reviewBusy ? "复盘中…" : "AI 复盘", kind: .secondary) {
                    Task { await doReview() }
                }
                .disabled(reviewBusy || (draftSummary.isEmpty && draftPoints.isEmpty))
            }
            if reviewBusy || !draftResult.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Group {
                    if draftResult.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("正在对照事前目标复盘…")
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.text3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        MarkdownView(text: draftResult)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous))
            } else {
                Text("沟通完点「AI 复盘」，结论会显示在这里")
                    .font(V3Font.microRegular)
                    .foregroundStyle(V3Color.text3)
            }
        }
    }

    // MARK: 后续建议

    private var adviceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("后续建议")
                    .font(V3Font.captionStrong)
                    .foregroundStyle(V3Color.text2)
                if !aiHint.isEmpty {
                    Text(aiHint)
                        .font(V3Font.microRegular)
                        .foregroundStyle(aiHint.hasPrefix("✅") ? V3Color.success : V3Color.warning)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(adviceEditing ? "完成" : "编辑") { adviceEditing.toggle() }
                    .buttonStyle(.plain)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.brand)
                if !adviceEditing {
                    Button(aiBusy ? "生成中…" : "重新生成") { Task { await aiCoach() } }
                        .buttonStyle(.plain)
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.brand)
                        .disabled(aiBusy)
                }
            }
            if adviceEditing {
                TextEditor(text: $draftAdvice)
                    .font(V3Font.label)
                    .foregroundStyle(V3Color.text)
                    .scrollContentBackground(.hidden)
                    .frame(height: 100)
                    .padding(6)
                    .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .strokeBorder(V3Color.line, lineWidth: 1))
            } else if draftAdvice.isEmpty {
                Text("暂无建议，可点右上角「重新生成」调用沟通教练")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous))
            } else {
                MarkdownView(text: draftAdvice)
                    .padding(12)
                    .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous))
            }
        }
    }

    // MARK: 小组件

    @ViewBuilder
    private func v3Field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(V3Font.captionStrong)
                .foregroundStyle(V3Color.text2)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func v3TextField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(V3Font.label)
            .foregroundStyle(V3Color.text)
            .modifier(V3InputBox())
    }

    /// CSS .chip：26 高胶囊，选中品牌底白字。
    private func v3ChipRow(_ current: String, items: [String], onPick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.self) { c in
                let on = current == c
                Button { onPick(c) } label: {
                    Text(c)
                        .font(.system(size: 12, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.white : V3Color.text2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(on ? V3Color.brand : Color.white.opacity(0.7)))
                        .overlay(Capsule().strokeBorder(on ? V3Color.brand : V3Color.line, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    private var statusChips: some View {
        HStack(spacing: 6) {
            ForEach(["待沟通", "已沟通"], id: \.self) { s in
                let on = draftStatus == s
                let tint = s == "待沟通" ? V3Color.warning : V3Color.success
                let bg = s == "待沟通" ? V3Color.warningBg : V3Color.successBg
                Button { draftStatus = s } label: {
                    Text(s)
                        .font(.system(size: 12, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? tint : V3Color.text2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(on ? bg : Color.white.opacity(0.7)))
                        .overlay(Capsule().strokeBorder(on ? tint.opacity(0.5) : V3Color.line, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 输入框外观（CSS .field .inp：min-height 36 / padding 8 11 / 圆角 9 / 白 85%）

private struct V3InputBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(minHeight: 36, alignment: .leading)
            .background(Color.white.opacity(0.85), in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1))
    }
}
