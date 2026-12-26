// 运行历史 sheet：列出 AIRun（Agent / 模型 / 耗时 / tokens），点开看完整输出。
//
// 分层：UI/Features/Agents 的只读展示层，数据来自 Store.aiRuns，不写库。
// 维护注意：列表用 List selection 绑定 AIRun?，删记录的逻辑不在这个文件里（在 Store），别在这边补。

import SwiftUI

struct AIRunHistory: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var selected: AIRun?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("运行历史").font(DSFont.h3)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(18)
            Divider()
            List(selection: Binding(get: { selected?.id }, set: { id in selected = store.aiRuns.first { $0.id == id } })) {
                ForEach(store.aiRuns) { r in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(r.agentName).font(.system(size: 12.5, weight: .medium))
                            // 失败 / 取消也会留痕（output 以 ❌ / ⏹ 开头）：列表上直接标出来
                            if r.output.hasPrefix("❌") {
                                Text("失败")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(DSColor.dangerText)
                                    .padding(.horizontal, 6)
                                    .frame(height: 16)
                                    .background(DSColor.dangerSoft)
                                    .clipShape(Capsule())
                            } else if r.output.hasPrefix("⏹") {
                                Text("已取消")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(DSColor.warningText)
                                    .padding(.horizontal, 6)
                                    .frame(height: 16)
                                    .background(DSColor.warningSoft)
                                    .clipShape(Capsule())
                            }
                            Spacer()
                            Text(r.createdAt).font(.system(size: 11, design: .monospaced)).foregroundStyle(DSColor.textTertiary)
                        }
                        // tokens / 耗时都取自这次调用；网关没回传 usage 时明确标「未回传」而不是显示假的 0
                        Text("\(r.model.isEmpty ? "—" : r.model) · \(String(format: "%.1f", r.duration))s · "
                             + (r.tokens > 0 ? "\(r.tokens) tokens" : "tokens 未回传"))
                            .font(.system(size: 11)).foregroundStyle(DSColor.textTertiary)
                    }
                    .padding(.vertical, 4)
                    .tag(r.id)
                }
            }
            Divider()
            if let s = selected {
                ScrollView {
                    MarkdownView(text: s.output)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(DSSpacing.cardPaddingCompact)
                }
                .frame(height: 280)
                .background(DSColor.surfaceAlt)
            }
        }
        .frame(width: 720, height: 560)
        .background(DSColor.surface)
    }
}
