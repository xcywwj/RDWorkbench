import SwiftUI

// MARK: - 导入邮件 sheet
//
// 职责：账户没配 IMAP 时的兜底入口——粘贴一封或多封邮件原文，解析、分类、批量入库。
// 位置：UI/Features/Mail 展示层；解析走 MailImportParser，分类走 MailRules，写库走 store.saveMail。
// 注意：多封用 --- 分隔是既定格式，示例文案与解析逻辑要一起改；导入后统一记一条 mail-classify 日志。

struct MailImportSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var accountId: Int64 = 0
    @State private var text = ""
    @State private var message = ""

    private let sample = """
    主题：腾讯云续费确认（12 月）
    发件人：腾讯云服务 <noreply@tencent.com>
    时间：\(DateUtil.today()) 09:12
    正文：
    您的云服务器 CVM 实例将于 12 月 1 日到期，请于到期前完成续费，否则实例将停机。
    续费金额：￥1,286.00（年付）
    如需调整配置或发票信息，请登录控制台处理。

    ---

    主题：【告警】订单服务 P99 延迟超过 800ms
    发件人：监控中心 <alert@ops.local>
    时间：\(DateUtil.today()) 08:40
    正文：
    订单服务 order-api 在 08:35-08:39 期间 P99 延迟达到 940ms，超过阈值 800ms，已自动恢复。
    影响范围：下单接口。请排查慢查询与连接池配置。

    ---

    主题：双 11 云产品限时 5 折，退订请点击
    发件人：云厂商市场部 <market@cloud.example>
    时间：\(DateUtil.today()) 07:20
    正文：
    全场云服务器限时 5 折，活动截止本周日。点击查看详情，退订请回复 TD。
    """

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("导入邮件").font(DSFont.h3).foregroundStyle(DSColor.text)
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(.plain).foregroundStyle(DSColor.textMuted)
            }
            Text("账户没配 IMAP 时用导入兜底：把邮件内容粘贴进来（多封用 --- 分隔），支持字段行：主题 / 发件人 / 时间 / 正文。已配置的账户走「同步收件箱」自动拉取。")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text("导入到账户").font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
                Picker("", selection: $accountId) {
                    Text("未绑定（默认）").tag(Int64(0))
                    ForEach(store.mailAccounts) { a in
                        Text(a.displayName.isEmpty ? a.provider : a.displayName).tag(a.id)
                    }
                }
                .labelsHidden()
                .frame(width: 160)
                Spacer()
                Button("填入示例邮件") { text = sample }
                    .buttonStyle(.dsSecondary)
            }

            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DSColor.surfaceAlt))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(DSColor.borderSoft, lineWidth: 1))
                .frame(minHeight: 240)

            if !message.isEmpty {
                Text(message).font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
            }

            HStack {
                Spacer()
                Button("导入并自动分类") { doImport() }
                    .buttonStyle(.dsPrimary)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 620, height: 560)
        .background(DSColor.surface)
        .onAppear { if accountId == 0 { accountId = store.mailAccounts.first?.id ?? 0 } }
    }

    private func doImport() {
        let blocks = MailImportParser.split(text)
        let account = store.mailAccounts.first { $0.id == accountId } ?? store.mailAccounts.first ?? MailAccount(provider: "QQ", address: "", displayName: "QQ 邮箱")
        var imported = 0
        var labelCount: [String: Int] = [:]
        for block in blocks {
            let p = MailImportParser.parse(block, fallbackAccount: account)
            var m = MailItem(accountId: account.id, subject: p.subject, fromName: p.fromName,
                             fromAddr: p.fromAddr, toAddrs: account.address, mailDate: p.mailDate,
                             body: p.body, folder: "收件箱", isRead: 0, isStarred: 0, label: "")
            m.label = MailRules.classify(subject: m.subject, from: m.fromAddr, body: m.body)
            _ = store.saveMail(m)
            imported += 1
            labelCount[m.label, default: 0] += 1
        }
        let summary = labelCount.keys.sorted().map { "\($0) \(labelCount[$0]!)" }.joined(separator: " · ")
        store.addMailLog(slug: "mail-classify", title: "导入 \(imported) 封并完成归类", detail: summary)
        message = "✅ 已导入 \(imported) 封：\(summary)"
        text = ""
    }
}
