import SwiftUI

// MARK: - 写邮件 sheet（AI 起草 + 发送 / 存草稿 / 发送队列）
//
// 职责：输入要点让 AI 生成正文或手写；支持存草稿、加入定时发送队列、立即 SMTP 发送。
// 位置：UI/Features/Mail 展示层；AI 走 MailAgentRunner.compose，发送走 MailService.send，
//       账户没配 SMTP 时退回调起系统邮件客户端。
// 注意：发送成功后会把草稿状态改成「已发送」留痕；这里不做重试，失败提示要能指向账户配置。

struct MailComposeSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var remote: RemoteSession
    @Environment(\.dismiss) private var dismiss

    var accountId: Int64
    var draft: MailDraft?

    @State private var to = ""
    @State private var subject = ""
    @State private var bodyText = ""
    @State private var points = ""
    @State private var tone = "正式"
    @State private var account: Int64 = 0
    @State private var busy = false
    @State private var message = ""
    @State private var advice = ""
    @State private var draftId: Int64 = 0
    @State private var sending = false

    private let tones = ["正式", "简洁", "友好", "坚定"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("写邮件").font(DSFont.h3).foregroundStyle(DSColor.text)
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(.plain).foregroundStyle(DSColor.textMuted)
            }

            HStack(spacing: 8) {
                Text("发件账户").font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
                Picker("", selection: $account) {
                    ForEach(store.mailAccounts) { a in
                        Text(a.displayName.isEmpty ? a.provider : a.displayName).tag(a.id)
                    }
                }
                .labelsHidden().frame(width: 150)
                Spacer()
                Text("语气").font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
                Picker("", selection: $tone) {
                    ForEach(tones, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(width: 90)
            }

            TextField("收件人邮箱", text: $to).textFieldStyle(.roundedBorder)
            TextField("主题", text: $subject).textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 4) {
                Text("要点（写给 AI 的输入，例如：确认腾讯云年付续费、要求 12 月前开票）")
                    .font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                HStack(spacing: 8) {
                    TextField("输入要点，AI 生成完整正文", text: $points, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...3)
                    Button { generate() } label: {
                        Label(busy ? "生成中" : "AI 生成", systemImage: "sparkles")
                    }
                    .buttonStyle(.dsPrimary)
                    .disabled(busy || points.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            TextEditor(text: $bodyText)
                .font(DSFont.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DSColor.surfaceAlt))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(DSColor.borderSoft, lineWidth: 1))
                .frame(minHeight: 190)

            if !advice.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "paperplane.circle").font(.system(size: 13)).foregroundStyle(DSColor.accent)
                    Text(advice).font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DSColor.accentSoft.opacity(0.4)))
            }

            if !message.isEmpty {
                Text(message).font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
            }

            HStack(spacing: 8) {
                Button("存为草稿") { saveDraft(status: "草稿") }.buttonStyle(.dsSecondary)
                Button("加入发送队列") { saveToOutbox() }.buttonStyle(.dsSecondary)
                Spacer()
                Button { sendNow() } label: {
                    Label(sending ? "发送中…" : "发送", systemImage: "paperplane.fill")
                }
                .buttonStyle(.dsPrimary)
                .disabled(to.isEmpty || subject.isEmpty || sending)
            }
        }
        .padding(20)
        .frame(width: 640, height: 620)
        .background(DSColor.surface)
        .onAppear(perform: setup)
    }

    private func setup() {
        if account == 0 {
            account = draft?.accountId ?? (accountId != 0 ? accountId : (store.mailAccounts.first?.id ?? 0))
        }
        if let d = draft {
            draftId = d.id
            to = d.toAddr
            subject = d.subject
            bodyText = d.body
            tone = d.tone
        }
    }

    private func generate() {
        busy = true
        message = ""
        Task {
            do {
                let out = try await MailAgentRunner.compose(points: points, tone: tone, to: to, store: store)
                subject = out.subject.isEmpty ? subject : out.subject
                bodyText = out.body
                message = "✅ 已生成草稿，可继续修改后发送"
                store.addMailLog(slug: "mail-compose", title: "起草：\(String((out.subject.isEmpty ? points : out.subject).prefix(20)))",
                                 detail: "语气 \(tone) · \(out.body.count) 字")
            } catch {
                message = "❌ " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            busy = false
        }
    }

    @discardableResult
    private func saveDraft(status: String) -> Int64 {
        var d = MailDraft(id: draftId, accountId: account, toAddr: to, subject: subject, body: bodyText, tone: tone, status: status)
        let id = store.saveMailDraft(d)
        draftId = id
        d.id = id
        message = "✅ 已保存草稿"
        return id
    }

    private func saveToOutbox() {
        let id = saveDraft(status: "待发送")
        let sendAt = MailSendAssist.suggestSendTime(from: Date())
        _ = store.saveOutbox(MailOutbox(draftId: id, toAddr: to, subject: subject, body: bodyText,
                                        sendAt: sendAt, status: "待发送", accountId: account))
        store.addMailLog(slug: "mail-send-assist", title: "加入队列：\(String(subject.prefix(20)))",
                         detail: "计划发送 \(sendAt)")
        message = "✅ 已加入发送队列，计划 \(sendAt) 发送"
    }

    private func sendNow() {
        guard let a = store.account(account) else { message = "请先选择发件账户"; return }
        // 在线模式：发信走服务端 SMTP（凭据在服务端）
        if RemoteBridge.shared.isOnline {
            sending = true
            message = "正在通过服务端发送…"
            Task {
                do {
                    try await remote.sendMail(accountId: a.id, to: to, subject: subject, body: bodyText)
                    saveDraft(status: "已发送")
                    store.addMailLog(slug: "mail-compose", title: "发送成功：\(String(subject.prefix(20)))",
                                     detail: "\(a.address) → \(to)（服务端）")
                    message = "✅ 已通过服务端发送给 \(to)"
                    await remote.refreshMail()
                } catch {
                    message = "❌ 发送失败：" + error.localizedDescription
                }
                sending = false
            }
            return
        }
        guard a.smtpReady else {
            MailComposer.openInMailClient(to: to, subject: subject, body: bodyText)
            saveDraft(status: "已发送")
            store.addMailLog(slug: "mail-compose", title: "调起客户端：\(String(subject.prefix(20)))", detail: "账户未配 SMTP，改用系统客户端 → \(to)")
            message = "该账户未配置 SMTP，已调起系统邮件客户端，请在客户端确认发送"
            return
        }
        sending = true
        message = "正在通过 SMTP 发送…"
        Task {
            do {
                try await MailService.send(account: a, to: to, subject: subject, body: bodyText, store: store)
                saveDraft(status: "已发送")
                store.addMailLog(slug: "mail-compose", title: "发送成功：\(String(subject.prefix(20)))",
                                 detail: "\(a.address) → \(to)")
                message = "✅ 已通过 \(a.smtpHost) 发送给 \(to)"
            } catch {
                message = "❌ 发送失败：" + MailService.message(error)
            }
            sending = false
        }
    }
}
