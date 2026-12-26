import SwiftUI

// 首页「今日报告」卡：展示最新晨报/收工总结，并提供一键生成。
// 数据来源：Store.reports（kind = 晨报 / 工作总结）；生成走 Service/Briefing/MorningBrief。
// 维护注意：
//   · 生成是长动作（收信 + Git + SSH + AI，约 30–60 秒），必须放 Task 里跑、按钮要禁用，
//     否则会把首页卡住；
//   · 手动生成当天已有报告时是覆盖，不会产生重复条目（MorningBrief.run 内部处理）；
//   · 不在这里改任何业务表，只在完成后刷新 store（saveReport 内部会 reload）。

struct BriefingCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var remote: RemoteSession
    @State private var runningMode: BriefingMode?
    @State private var message = ""

    private var latest: ReportItem? {
        store.reports
            .filter { $0.kind == "晨报" || $0.kind == "工作总结" }
            .sorted { ($0.reportDate, $0.createdAt) > ($1.reportDate, $1.createdAt) }
            .first
    }

    private var todayDone: Bool { latest?.reportDate == DateUtil.today() }

    var body: some View {
        DSCard(padding: DSSpacing.cardPaddingCompact) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Text("今日报告")
                        .font(DSFont.h3)
                        .foregroundStyle(DSColor.text)
                    if todayDone {
                        Text("已生成")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DSColor.successText)
                            .padding(.horizontal, 6)
                            .frame(height: 16)
                            .background(Capsule().fill(DSColor.successSoft))
                    }
                    Spacer(minLength: 0)
                    Button {
                        run(.morning)
                    } label: {
                        Image(systemName: "sun.max")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DSColor.primary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(DSColor.primarySoft))
                    }
                    .buttonStyle(.plain)
                    .disabled(runningMode != nil)
                    .help("生成晨报")

                    Button {
                        run(.evening)
                    } label: {
                        Image(systemName: "moon.stars")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DSColor.primary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(DSColor.primarySoft))
                    }
                    .buttonStyle(.plain)
                    .disabled(runningMode != nil)
                    .help("生成收工总结")
                }

                if let runningMode {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("正在生成\(runningMode.displayName)…（约 30–60 秒）")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textTertiary)
                    }
                } else if let r = latest {
                    Text(r.title)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                    // 与「汇报与总结」页共用同一套 Markdown 渲染（标题/列表/表格），不再手剥字符串
                    MarkdownPreview(text: r.content, size: 10.5, maxBlocks: 6)
                    HStack(spacing: 8) {
                        Text(r.reportDate)
                            .font(.system(size: 9.5))
                            .foregroundStyle(DSColor.textMuted)
                        Spacer(minLength: 0)
                        Button("查看全部") {
                            NotificationCenter.default.post(name: .wbNavigate, object: NavItem.reports.rawValue)
                        }
                        .buttonStyle(.plain)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.primary)
                    }
                } else {
                    EmptyHint(text: "还没有报告；点右上角 ☀️ / 🌙 生成今天的第一份", icon: "doc.text")
                }

                if !message.isEmpty {
                    Text(message)
                        .font(.system(size: 9.5))
                        .foregroundStyle(DSColor.textMuted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func run(_ mode: BriefingMode) {
        guard runningMode == nil else { return }
        runningMode = mode
        message = ""
        Task { @MainActor in
            defer { runningMode = nil }
            if remote.onlineMode {
                do {
                    try await remote.runCloudBriefing(mode)
                    if let error = await remote.refreshData() {
                        message = "云端报告已生成，刷新失败：\(error)"
                    } else {
                        message = "云端报告已就绪"
                    }
                } catch {
                    message = "生成失败：\(RemoteSession.remoteErrorText(error))"
                }
                return
            }
            let out = await MorningBrief.run(mode: mode, store: store, trigger: "manual")
            message = out.ok
                ? "已生成（\(out.usedAI ? "AI 汇总" : "素材版")，\(out.tokens) tokens）"
                : "生成失败：\(out.errorText)"
        }
    }
}
