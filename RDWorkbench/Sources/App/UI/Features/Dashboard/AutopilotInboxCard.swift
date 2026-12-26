// 首页「待确认行动项」卡片：邮件值守里需要用户点头才落库的动作。
//
// 为什么放首页：值守的确认档动作是「AI 已经想好要动数据、等你拍板」，
// 用户一天里最常看的就是首页；只在设置页里能找到入口太深。
// 与设置页「邮件值守」、飞书确认卡共用同一套执行器（MailAutopilot.apply/skip），
// DB 里的 status 是唯一事实来源，重复点/重启都不会重复执行。
//
// 分层：UI/Features/Dashboard 的展示层，逻辑全在 MailAutopilot / Store+Autopilot。

import SwiftUI

struct AutopilotInboxCard: View {
    @EnvironmentObject var store: Store
    @State private var busy: Int64 = 0
    @State private var hint = ""

    var body: some View {
        let items = store.autopilotAwaitingItems
        if !items.isEmpty {
            DSCard(padding: DSSpacing.cardPaddingCompact) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "envelope.badge.shield.half.filled")
                            .font(.system(size: 11))
                            .foregroundStyle(DSColor.warningText)
                        Text("等你确认 (\(items.count))")
                            .font(DSFont.captionStrong)
                            .foregroundStyle(DSColor.text)
                        Spacer(minLength: 0)
                        Text("邮件值守")
                            .font(.system(size: 9.5))
                            .foregroundStyle(DSColor.textTertiary)
                    }

                    ForEach(items.prefix(3)) { item in
                        row(item)
                    }
                    if items.count > 3 {
                        Text("还有 \(items.count - 3) 条，去「设置 → 邮件值守」处理")
                            .font(.system(size: 9.5))
                            .foregroundStyle(DSColor.textMuted)
                    }
                    if !hint.isEmpty {
                        Text(hint)
                            .font(.system(size: 9.5))
                            .foregroundStyle(DSColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func row(_ item: AutopilotItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DSColor.text)
                .lineLimit(2)
            if !item.mailSubject.isEmpty {
                Text("来自：\(item.mailSubject)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(DSColor.textTertiary)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                Button("执行") { decide(item, run: true) }
                    .buttonStyle(.dsSecondary)
                    .controlSize(.small)
                    .disabled(busy != 0)
                Button("忽略") { decide(item, run: false) }
                    .buttonStyle(.dsSecondary)
                    .controlSize(.small)
                    .disabled(busy != 0)
                if busy == item.id {
                    ProgressView().controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).fill(DSColor.surfaceAlt))
    }

    private func decide(_ item: AutopilotItem, run: Bool) {
        guard busy == 0 else { return }
        busy = item.id
        // 执行器是主线程同步逻辑（只做本地落库），起一个主 actor 任务避免阻塞按钮状态刷新
        Task { @MainActor in
            let r = run
                ? MailAutopilot.apply(itemId: item.id, store: store)
                : MailAutopilot.skip(itemId: item.id, store: store)
            hint = r
            busy = 0
        }
    }
}
