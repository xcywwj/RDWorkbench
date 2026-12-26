import SwiftUI

// MARK: - 今日邮件简报 sheet
//
// 职责：展示 MailAgentRunner.digest 生成的 Markdown 简报（加载中显示汇总提示）。
// 位置：UI/Features/Mail 展示层，由 MailAgentsView 打开。
// 注意：文本与 loading 由父视图传入，本文件只渲染；不要在这里重复触发模型调用（会重复计费）。

struct MailDigestSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @Binding var text: String
    let loading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("今日邮件简报").font(DSFont.h3).foregroundStyle(DSColor.text)
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(.dsSecondary)
            }
            Divider().overlay(DSColor.divider)
            ScrollView {
                if loading {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("汇总未读邮件中…").font(DSFont.caption).foregroundStyle(DSColor.textTertiary) }
                } else {
                    MarkdownView(text: text)
                }
            }
        }
        .padding(20)
        .frame(width: 620, height: 520)
        .background(DSColor.surface)
    }
}
