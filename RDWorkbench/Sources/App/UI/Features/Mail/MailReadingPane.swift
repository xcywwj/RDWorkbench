import SwiftUI

// MARK: - 阅读 / 草稿详情面板（v3 · `.mail-body`）
//
// 职责：邮箱右栏——邮件正文（有 HTML 用 WKWebView 渲染，否则纯文本）与草稿详情的展示和操作按钮。
// 位置：UI/Features/Mail 展示层，由 MailCenterView 传入当前选中项和回调，自己不持有选中态。
// 视觉：mail.html `.mail-body`（padding 20×22 / h2 18 bold / from 行 30pt 圆形头像 + 分隔线 / 正文 14 text2 1.8 行高）；
//       原有「改分类 / 星标 / AI 摘要 / 交给管家 / 转为待办 / 回复 / 删除」按钮保留为 24pt 小按钮，按可用宽度自动换行。
// 注意：删除 / 回复 / 继续编辑都要回调父视图改选中态，别在这里直接改 selectedMailId；
//       正文里的链接由 MailHTMLView 交给系统浏览器，不在面板内跳转。

struct MailReadingPane: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var app: AppState

    // 邮件转待办的在线回执：成功给「打开任务」，失败给「重试」
    @State private var taskBusy = false
    @State private var taskMessage = ""
    @State private var taskMessageError = false
    @State private var createdTaskId: Int64?

    let mail: MailItem?
    let draft: MailDraft?

    // 选中态与 sheet 开关都由 MailCenterView 持有：面板只负责「发起动作」，避免两处状态各存一份
    let onSummarize: (MailItem) -> Void
    let onReply: (MailItem) -> Void
    let onDeleteMail: (MailItem) -> Void
    let onContinueDraft: (MailDraft) -> Void
    let onDeleteDraft: (MailDraft) -> Void

    var body: some View {
        Group {
            if let d = draft {
                draftDetail(d)
            } else if let m = mail {
                mailDetail(m)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.50))
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            V3EmptyHint(text: "选一封邮件查看正文")
                .padding(.horizontal, 22)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 邮件

    private func mailDetail(_ m: MailItem) -> some View {
        Group {
            if m.htmlBody.isEmpty {
                // 视觉稿 .mail-body 整块滚动：标题 / from / 工具行 + 正文
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        mailHeader(m)
                        Text(m.body)
                            .font(V3Font.body)
                            .foregroundStyle(V3Color.text2)
                            .lineSpacing(7)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 18)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 20)
                    .padding(.bottom, 22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                // HTML 正文交给 WKWebView 自己滚动，头部固定
                VStack(spacing: 0) {
                    mailHeader(m)
                        .padding(.horizontal, 22)
                        .padding(.top, 20)
                        .padding(.bottom, 14)
                    Rectangle().fill(V3Color.line).frame(height: 1)
                    MailHTMLView(html: m.htmlBody)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private func mailHeader(_ m: MailItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(m.subject.isEmpty ? "（无主题）" : m.subject)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(V3Color.text)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 14)

            fromRow(m)

            MailActionFlow(spacing: 6, lineSpacing: 6) {
                V3Button(m.isStarred == 1 ? "已星标" : "星标",
                         systemName: m.isStarred == 1 ? "star.fill" : "star",
                         kind: .mini) { store.toggleMailStar(m.id) }

                V3Button("AI 摘要", systemName: "sparkles", kind: .mini) { onSummarize(m) }

                V3Button("交给管家", systemName: "bubble.left.and.text.bubble.right", kind: .mini) {
                    handOffToAgent(m)
                }
                .help("带这封邮件作为上下文，跳到 AI 助手里问")

                V3Button("转为待办", systemName: "checklist", kind: .mini) { addTaskFrom(m) }
                    .disabled(taskBusy)

                labelMenu(m)

                V3Button("回复", systemName: "arrowshape.turn.up.left", kind: .primary) { onReply(m) }

                deleteButton(m)
            }
            .padding(.top, 12)

            if !taskMessage.isEmpty || createdTaskId != nil {
                HStack(spacing: 8) {
                    Text(taskMessage)
                        .font(V3Font.caption)
                        .foregroundStyle(taskMessageError ? V3Color.danger : V3Color.text3)
                    if taskMessageError {
                        Button("重试") { addTaskFrom(m) }
                            .buttonStyle(.plain)
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.brand)
                    }
                    if let id = createdTaskId {
                        Button("打开任务") {
                            app.pendingOpenTaskId = id
                            app.requestedModule = .tasks
                        }
                        .buttonStyle(.plain)
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.brand)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 8)
            }
        }
    }

    /// `.mail-body .from`：30pt 圆形头像 + 发件人·时间·收件人（12pt text3）+ 账户/分类标签。
    private func fromRow(_ m: MailItem) -> some View {
        let sender = m.fromName.isEmpty ? m.fromAddr : m.fromName
        let trimmed = sender.trimmingCharacters(in: .whitespacesAndNewlines)
        let initial = String(trimmed.prefix(1)).uppercased()
        let to = recipient(m)
        return HStack(spacing: 10) {
            Text(initial.isEmpty ? "邮" : initial)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(V3Color.brand, in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("\(sender) · \(m.mailDate)")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
                if !to.isEmpty {
                    Text("收件人 \(to)")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                V3Tag(store.accountName(m.accountId), tone: .neutral)
                if !m.label.isEmpty {
                    V3Tag(m.label, tone: MailRules.v3Tone(m.label))
                }
            }
        }
        .padding(.bottom, 14)
        .overlay(alignment: .bottom) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
    }

    private func recipient(_ m: MailItem) -> String {
        if !m.toAddrs.isEmpty { return m.toAddrs }
        return store.mailAccounts.first { $0.id == m.accountId }?.address ?? ""
    }

    /// 改分类（原 Menu + 四个标签，外观对齐 24pt mini 按钮）
    private func labelMenu(_ m: MailItem) -> some View {
        Menu {
            ForEach(MailRules.labels, id: \.self) { l in
                Button(l) { store.setMailLabel(m.id, l) }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "tag").font(.system(size: 9, weight: .semibold))
                Text("改分类").font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(V3Color.text2)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.80)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func deleteButton(_ m: MailItem) -> some View {
        Button(role: .destructive) { onDeleteMail(m) } label: {
            Image(systemName: "trash")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(V3Color.text2)
                .frame(width: 28, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.80)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(V3Color.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("删除邮件")
    }

    // MARK: 草稿

    private func draftDetail(_ d: MailDraft) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(d.subject.isEmpty ? "（无主题）" : d.subject)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(V3Color.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 14)

                HStack(spacing: 10) {
                    Text("草")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(V3Color.brand, in: Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        Text("草稿 · \(d.createdAt)")
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.text3)
                            .lineLimit(1)
                        Text("收件人 \(d.toAddr.isEmpty ? "未填" : d.toAddr)")
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.text3)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 5) {
                        V3Tag(d.status, tone: d.status == "已发送" ? .done : .neutral)
                        V3Tag("语气 \(d.tone)", tone: .doing)
                    }
                }
                .padding(.bottom, 14)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(V3Color.line).frame(height: 1)
                }

                MailActionFlow(spacing: 6, lineSpacing: 6) {
                    V3Button("用邮件客户端发送", systemName: "paperplane", kind: .primary) {
                        MailComposer.openInMailClient(to: d.toAddr, subject: d.subject, body: d.body)
                        var copy = d; copy.status = "已发送"
                        store.saveMailDraft(copy)
                        store.addMailLog(slug: "mail-compose", title: "已发送：\(d.subject)", detail: "收件人 \(d.toAddr)")
                    }
                    V3Button("继续编辑", systemName: "pencil", kind: .secondary) { onContinueDraft(d) }
                    V3Button("删除", systemName: "trash", kind: .mini) { onDeleteDraft(d) }
                }
                .padding(.top, 12)

                Text(d.body)
                    .font(V3Font.body)
                    .foregroundStyle(V3Color.text2)
                    .lineSpacing(7)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 18)
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: 动作

    /// 带邮件上下文跳到 AI 助手（后端按 contextType/contextId 注入正文与摘要）。
    private func handOffToAgent(_ m: MailItem) {
        let subject = m.subject.isEmpty ? (m.fromName.isEmpty ? m.fromAddr : m.fromName) : m.subject
        app.chatContext = ChatContext(
            type: "mail",
            id: m.id,
            label: "邮件 · \(subject)",
            prefill: "请帮我看看这封邮件，给个处理建议：\(subject)")
        app.requestedModule = .hermes
    }

    /// 邮件转任务看板：等在线写入确认后再回执；成功给「打开任务」，失败保留重试。
    private func addTaskFrom(_ m: MailItem) {
        if taskBusy { return }
        taskBusy = true
        taskMessage = "正在创建任务…"
        taskMessageError = false
        createdTaskId = nil
        var t = TaskItem(title: "处理邮件：" + m.subject)
        let sender = m.fromName.isEmpty ? m.fromAddr : m.fromName
        t.detail = "来源：邮件「\(m.subject)」（\(sender) · \(m.mailDate)）"
        t.priority = m.label == "告警" ? "高" : "中"
        t.dueDate = DateUtil.today()
        Task {
            let error = await store.saveTaskAndWait(t, version: nil)
            taskBusy = false
            if let error {
                taskMessage = "创建失败：\(error)"
                taskMessageError = true
            } else {
                let created = store.tasks
                    .filter { $0.title == t.title && $0.detail.hasPrefix("来源：邮件") }
                    .max(by: { $0.id < $1.id })
                createdTaskId = created?.id
                taskMessage = "已创建任务「\(t.title)」" + (created.map { " #\($0.id)" } ?? "")
                store.addMailLog(slug: "mail-classify", title: "转待办：\(String(m.subject.prefix(18)))",
                                 detail: "已创建任务 #\(created?.id ?? 0)")
            }
        }
    }
}

// MARK: - 工具行换行布局

/// 阅读面板宽度较窄时让 24pt 小按钮自动折行（不裁切、不横向滚动）。
private struct MailActionFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    private struct Arrangement {
        var rows: [[Int]] = []
        var widths: [CGFloat] = []
        var heights: [CGFloat] = []
        var totalHeight: CGFloat = 0
        var maxWidth: CGFloat = 0
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> Arrangement {
        var out = Arrangement()
        out.rows = [[]]
        out.widths = [0]
        out.heights = [0]
        let limit: CGFloat = (maxWidth.isFinite && maxWidth > 0) ? maxWidth : .greatestFiniteMagnitude
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let current = out.rows.count - 1
            let extra = out.rows[current].isEmpty ? size.width : size.width + spacing
            if !out.rows[current].isEmpty, out.widths[current] + extra > limit {
                out.rows.append([index])
                out.widths.append(size.width)
                out.heights.append(size.height)
            } else {
                out.rows[current].append(index)
                out.widths[current] += extra
                out.heights[current] = max(out.heights[current], size.height)
            }
        }
        let gaps = CGFloat(max(0, out.rows.count - 1)) * lineSpacing
        out.totalHeight = out.heights.reduce(0, +) + gaps
        out.maxWidth = out.widths.max() ?? 0
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let a = arrange(maxWidth: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? a.maxWidth, height: a.totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (rowIndex, row) in a.rows.enumerated() {
            var x = bounds.minX
            let rowHeight = a.heights[rowIndex]
            for index in row {
                let view = subviews[index]
                let size = view.sizeThatFits(.unspecified)
                view.place(at: CGPoint(x: x, y: y + (rowHeight - size.height) / 2),
                           anchor: .topLeading,
                           proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += rowHeight + lineSpacing
        }
    }
}
