import SwiftUI

// MARK: - 单封邮件 AI 摘要 sheet
//
// 职责：展示单封邮件的 AI 简报（Markdown），生成中显示进度。
// 位置：UI/Features/Mail 展示层；文本由 MailCenterView 传入（MailAgentRunner.run slug=mail-digest）。
// 注意：只负责展示，不自己调模型——加载态与文本由父视图持有，关掉再开不会丢结果。

struct MailSummarySheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let mail: MailItem
    @Binding var text: String
    let loading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("AI 摘要").font(DSFont.h3).foregroundStyle(DSColor.text)
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(.dsSecondary)
            }
            Text(mail.subject).font(DSFont.caption).foregroundStyle(DSColor.textTertiary).lineLimit(2)
            Divider().overlay(DSColor.divider)
            ScrollView {
                if loading && text.isEmpty {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在生成…").font(DSFont.caption).foregroundStyle(DSColor.textTertiary) }
                        .padding(.top, 8)
                } else {
                    MarkdownView(text: text)
                }
            }
        }
        .padding(20)
        .frame(width: 560, height: 440)
        .background(DSColor.surface)
    }
}
