import SwiftUI

// MARK: - 发送队列 sheet（定时发送 / 撤回）
//
// 职责：展示 mail_outbox 队列，到点手动发、撤回，以及发送结果提示。
// 位置：UI/Features/Mail 展示层；发送走 MailService.sendOutbox，状态回写走 store.setOutboxStatus。
// 注意：撤回只是把状态改成「已撤回」，不做协议层撤回；发送失败不要静默，提示要指回账户配置。

struct MailOutboxSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("发送队列").font(DSFont.h3).foregroundStyle(DSColor.text)
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(.dsSecondary)
            }
            Text("定时发送：到点后点「现在发送」直接走 SMTP 发出（账户需已配置）；30 秒内可撤回。")
                .font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if store.mailOutbox.isEmpty {
                EmptyHint(text: "队列为空，写邮件时选「加入发送队列」", icon: "tray")
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(store.mailOutbox) { o in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(o.subject.isEmpty ? "（无主题）" : o.subject)
                                        .font(DSFont.body).foregroundStyle(DSColor.text).lineLimit(1)
                                    Text("收件人：\(o.toAddr.isEmpty ? "未填" : o.toAddr) · 计划 \(o.sendAt)")
                                        .font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                                }
                                Spacer(minLength: 6)
                                DSTag(text: o.status, tone: o.status == "已发送" ? .success : (o.status == "已撤回" ? .neutral : .warning))
                                if o.status == "待发送" {
                                    Button("现在发送") {
                                        message = "正在发送…"
                                        Task {
                                            let ok = await MailService.sendOutbox(o, store: store)
                                            message = ok ? "已发送：\(o.subject)" : "发送失败，到账户配置检查 SMTP"
                                        }
                                    }
                                    .buttonStyle(.dsPrimary)
                                    Button("撤回") {
                                        store.setOutboxStatus(o.id, "已撤回")
                                        message = "已撤回：\(o.subject)"
                                    }
                                    .buttonStyle(.dsSecondary)
                                }
                            }
                            .padding(.vertical, 8)
                            Divider().overlay(DSColor.divider)
                        }
                    }
                }
            }
            if !message.isEmpty {
                Text(message).font(DSFont.caption).foregroundStyle(DSColor.successText)
            }
        }
        .padding(20)
        .frame(width: 620, height: 460)
        .background(DSColor.surface)
    }
}
