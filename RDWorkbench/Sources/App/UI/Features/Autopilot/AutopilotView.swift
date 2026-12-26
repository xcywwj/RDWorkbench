import SwiftUI

// MARK: - 邮件值守（v2.0 Mail Autopilot）UI
//
// 交互契约见 RDWorkbench/docs/邮件值守设计.md：
//   · 开关        → MailAutopilot.enabled(store:) / setEnabled(_, store:)
//   · 待确认项 执行/忽略 → MailAutopilot.apply(itemId:store:) / skip(itemId:store:)
//   · 立即值守    → MailAutopilot.run(store:trigger:)
//   · 记录 sheet  → 最近 20 条 run + items，自动档 applied 可撤销（MailAutopilot.undo）
//
// 数据只读 store.autopilotRuns / store.autopilotItems；所有写操作走 MailAutopilot，UI 不碰 SQL。
// 设计约束：全部复用 DesignSystem.swift 的 DSCard / DSSectionHeader / DSFont / DSColor / dsSecondary。

// MARK: - 设置页「邮件值守」卡

struct AutopilotCard: View {
    @EnvironmentObject var store: Store

    /// 「立即值守」运行中
    @State private var running = false
    /// 操作回执（执行 / 忽略 / 开关 / 本轮结果）
    @State private var message = ""
    @State private var messageOk = true
    @State private var showLog = false

    private var awaiting: [AutopilotItem] { store.autopilotItems.filter { $0.isAwaiting } }

    var body: some View {
        DSCard {
            VStack(alignment: .leading, spacing: 14) {
                DSSectionHeader(title: "邮件值守",
                                caption: "定时读新邮件：低风险自动落库，其余发飞书确认")

                toggleRow
                Divider().overlay(DSColor.divider)
                latestRun
                awaitingSection
                actionRow
                if !message.isEmpty { APMessageLine(text: message, ok: messageOk) }
            }
        }
        .sheet(isPresented: $showLog) {
            AutopilotLogSheet().environmentObject(store)
        }
        .task { store.reloadAutopilot() }
    }

    // MARK: 开关

    private var toggleRow: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(
                get: { MailAutopilot.enabled(store: store) },
                set: { on in
                    MailAutopilot.setEnabled(on, store: store)
                    store.reloadAutopilot()
                    messageOk = true
                    message = on
                        ? "✅ 已开启值守：下一轮定时器开始处理新邮件（只处理开启后的新邮件，不回灌历史）"
                        : "已关闭值守：定时任务仍在，但不会读邮件"
                }))
                .toggleStyle(.switch)
                .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                Text("启用邮件值守")
                    .font(DSFont.body)
                    .foregroundStyle(DSColor.text)
                Text(MailAutopilot.enabled(store: store)
                     ? "已开启 · 应用运行期间每 30 分钟自动跑一轮，只处理开启之后的新邮件"
                     : "已关闭 · 打开后从当前收件箱位置开始，不会把历史邮件一次性灌进模型")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            DSTag(text: MailAutopilot.enabled(store: store) ? "值守中" : "已暂停",
                  tone: MailAutopilot.enabled(store: store) ? .success : .neutral)
        }
    }

    // MARK: 最近一次运行

    @ViewBuilder
    private var latestRun: some View {
        if let run = store.autopilotRuns.first {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DSColor.primary)
                    Text("上次值守 \(apRelativeRun(run))")
                        .font(DSFont.captionStrong)
                        .foregroundStyle(DSColor.textSecondary)
                    DSTag(text: apRunStatusName(run.status), tone: apRunStatusTone(run.status))
                    Spacer(minLength: 0)
                    if run.isRunning { ProgressView().controlSize(.mini) }
                }
                Text(run.oneLine)
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DSColor.text)
                if !run.summary.isEmpty {
                    Text(run.summary)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            apHintBox(icon: "clock.badge.questionmark",
                      title: "还没有值守记录",
                      text: "点下面的「立即值守」先跑一次；开启后每 30 分钟自动处理新邮件。")
        }
    }

    // MARK: 待确认项

    @ViewBuilder
    private var awaitingSection: some View {
        if awaiting.isEmpty {
            apHintBox(icon: "checkmark.circle",
                      title: "没有待确认项",
                      text: "建任务、补备注、存草稿会自动落库；改状态、改期这类动作会在这里等你拍板。")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("待确认").font(DSFont.label).foregroundStyle(DSColor.textSecondary)
                    Text("\(awaiting.count) 项").font(DSFont.caption).foregroundStyle(DSColor.warningText)
                    Spacer(minLength: 0)
                    Text("点「执行」才落库").font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
                }
                VStack(spacing: 0) {
                    ForEach(Array(awaiting.prefix(5))) { item in
                        awaitingRow(item)
                        if item.id != awaiting.prefix(5).last?.id {
                            Divider().overlay(DSColor.divider)
                        }
                    }
                }
            }
        }
    }

    private func awaitingRow(_ item: AutopilotItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: apKindIcon(item.kind))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DSColor.warningText)
                .frame(width: 18, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? item.kindName : item.title)
                    .font(DSFont.body)
                    .foregroundStyle(DSColor.text)
                    .lineLimit(2)
                Text(apMailLine(item))
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("执行") { decide(item, apply: true) }
                .buttonStyle(.dsPrimary)
            Button("忽略") { decide(item, apply: false) }
                .buttonStyle(.dsSecondary)
        }
        .padding(.vertical, 7)
    }

    // MARK: 操作区

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                runNow()
            } label: {
                if running {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("值守中…")
                    }
                } else {
                    Label("立即值守", systemImage: "play.circle")
                }
            }
            .buttonStyle(.dsPrimary)
            .disabled(running)

            Button {
                showLog = true
            } label: {
                Label("查看记录", systemImage: "list.bullet.rectangle")
            }
            .buttonStyle(.dsSecondary)

            Spacer(minLength: 0)

            if running {
                Text("正在读取新邮件并调用模型，可能需要几十秒")
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
            }
        }
    }

    // MARK: 动作

    private func runNow() {
        guard !running else { return }
        running = true
        message = ""
        Task {
            let run = await MailAutopilot.run(store: store, trigger: "manual")
            store.reloadAutopilot()
            running = false
            if run.status == "failed" {
                messageOk = false
                message = "❌ 本轮未完成：\(run.summary.isEmpty ? "模型或网络不可用，稍后再试" : run.summary)"
            } else if run.scanned == 0 {
                messageOk = true
                message = "本轮没有新邮件需要处理（\(run.oneLine)）"
            } else {
                messageOk = true
                message = "✅ 本轮完成：\(run.oneLine)"
                    + (run.awaiting > 0 ? "，待确认项可在下方点「执行」" : "")
            }
        }
    }

    private func decide(_ item: AutopilotItem, apply: Bool) {
        let receipt = apply
            ? MailAutopilot.apply(itemId: item.id, store: store)
            : MailAutopilot.skip(itemId: item.id, store: store)
        store.reloadAutopilot()
        messageOk = apReceiptOk(receipt)
        message = receipt
    }
}

// MARK: - 值守记录 sheet

struct AutopilotLogSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var message = ""
    @State private var messageOk = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("值守记录").font(DSFont.h3).foregroundStyle(DSColor.text)
                    Text("最近 20 次运行 · 自动档动作可撤销；确认档点「执行」才落库")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textTertiary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.dsSecondary)
            }

            Divider().overlay(DSColor.divider)

            if !message.isEmpty { APMessageLine(text: message, ok: messageOk) }

            if store.autopilotRuns.isEmpty {
                DSEmptyState(systemName: "clock.badge.questionmark",
                             title: "还没有值守记录",
                             message: "回到设置页点「立即值守」，或开启邮件值守后等下一轮定时器自动产生记录。")
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(store.autopilotRuns.prefix(20))) { run in
                            runBlock(run)
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
        }
        .padding(20)
        .frame(width: 760, height: 600)
        .background(DSColor.surface)
        .task { store.reloadAutopilot() }
    }

    // MARK: 单次运行

    private func runBlock(_ run: AutopilotRun) -> some View {
        let items = store.autopilotItems.filter { $0.runId == run.id }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(apTriggerName(run.trigger)) · \(run.startedAt.isEmpty ? "—" : run.startedAt)")
                    .font(DSFont.captionStrong)
                    .foregroundStyle(DSColor.text)
                DSTag(text: apRunStatusName(run.status), tone: apRunStatusTone(run.status))
                Spacer(minLength: 0)
                Text(run.isRunning ? "运行中…" : DateUtil.relative(run.finishedAt.isEmpty ? run.startedAt : run.finishedAt))
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
            }

            Text(run.oneLine)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textSecondary)

            if !run.summary.isEmpty {
                Text(run.summary)
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if items.isEmpty {
                Text("本轮没有产生行动项")
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        logItemRow(item)
                        if item.id != items.last?.id {
                            Divider().overlay(DSColor.divider)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous)
                .fill(DSColor.surfaceAlt)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous)
                .stroke(DSColor.borderSoft, lineWidth: 1)
        )
    }

    private func logItemRow(_ item: AutopilotItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            DSTag(text: item.tierName, tone: item.tier == "auto" ? .primary : .warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? item.kindName : item.title)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.text)
                Text(apMailLine(item))
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
                    .lineLimit(1)
                if !item.receipt.isEmpty {
                    Text(item.receipt)
                        .font(DSFont.micro)
                        .foregroundStyle(DSColor.textTertiary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            DSTag(text: item.statusName, tone: apItemStatusTone(item.status))
            if item.canUndo {
                Button("撤销") { undo(item) }
                    .buttonStyle(.dsSecondary)
            }
        }
        .padding(.vertical, 7)
    }

    // MARK: 撤销

    private func undo(_ item: AutopilotItem) {
        let receipt = MailAutopilot.undo(itemId: item.id, store: store)
        store.reloadAutopilot()
        messageOk = apReceiptOk(receipt)
        message = receipt
    }
}

// MARK: - 本文件共用的小控件 / 文案映射

/// 统一的操作回执行（设置卡与记录 sheet 共用）
private struct APMessageLine: View {
    let text: String
    let ok: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 11))
            Text(text
                .replacingOccurrences(of: "✅ ", with: "")
                .replacingOccurrences(of: "❌ ", with: ""))
                .font(DSFont.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(ok ? DSColor.successText : DSColor.dangerText)
    }
}

/// 空态 / 说明条（设置页卡片内保持紧凑，不用整块 DSEmptyState）
private func apHintBox(icon: String, title: String, text: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(DSColor.textTertiary)
            .frame(width: 18, height: 18)
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(DSFont.captionStrong)
                .foregroundStyle(DSColor.textSecondary)
            Text(text)
                .font(DSFont.micro)
                .foregroundStyle(DSColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
        RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous)
            .fill(DSColor.surfaceAlt)
    )
}

/// run 的时间：优先用结束时间，运行中回退到开始时间
private func apRelativeRun(_ run: AutopilotRun) -> String {
    let t = run.finishedAt.isEmpty ? run.startedAt : run.finishedAt
    return t.isEmpty ? "刚刚" : DateUtil.relative(t)
}

private func apTriggerName(_ trigger: String) -> String {
    switch trigger {
    case "schedule": return "定时"
    case "manual": return "手动"
    case "cli": return "命令行"
    case "smoke": return "自检"
    default: return trigger
    }
}

private func apRunStatusName(_ status: String) -> String {
    switch status {
    case "running": return "运行中"
    case "ok": return "完成"
    case "partial": return "部分完成"
    case "failed": return "失败"
    case "skipped": return "已跳过"
    default: return status
    }
}

private func apRunStatusTone(_ status: String) -> DSTag.Tone {
    switch status {
    case "ok": return .success
    case "partial": return .warning
    case "failed": return .danger
    case "skipped": return .info
    case "running": return .info
    default: return .neutral
    }
}

private func apItemStatusTone(_ status: String) -> DSTag.Tone {
    switch status {
    case "applied": return .success
    case "awaiting": return .warning
    case "failed": return .danger
    case "skipped": return .neutral
    case "undone": return .neutral
    default: return .neutral
    }
}

/// 回执是否算成功：成功回执可能带 ✅ 前缀，也可能是「已忽略 / 已撤销」这类中性文案
private func apReceiptOk(_ receipt: String) -> Bool {
    !receipt.contains("❌") && !receipt.contains("失败")
}

private func apKindIcon(_ kind: String) -> String {
    switch kind {
    case "create_task": return "plus.circle"
    case "append_task_detail": return "text.badge.plus"
    case "save_mail_draft": return "square.and.pencil"
    case "update_task": return "pencil"
    case "set_task_status": return "arrow.triangle.2.circlepath"
    case "create_meeting": return "person.2"
    case "create_event": return "calendar"
    case "schedule_set": return "clock"
    default: return "sparkles"
    }
}

/// 行动项一行里的「动作 · 来源邮件」说明
private func apMailLine(_ item: AutopilotItem) -> String {
    var parts: [String] = [item.kindName]
    if !item.mailSubject.isEmpty { parts.append("邮件：\(item.mailSubject)") }
    if !item.mailFrom.isEmpty { parts.append(item.mailFrom) }
    return parts.joined(separator: " · ")
}
