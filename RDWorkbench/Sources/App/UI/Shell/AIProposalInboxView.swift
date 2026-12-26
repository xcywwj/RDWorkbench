import SwiftUI

/// /api/v1/inbox 的统一提议项：proactive_proposal（会议→任务 / 重要邮件→回复）+ agent_suggestions（对话建议）
struct RemoteInboxItem: Decodable, Identifiable {
    let uid: String
    let source: String
    let sourceId: Int64
    let kind: String
    let title: String
    let detail: String?
    let nextAction: String?
    let status: String
    let createdAt: String?
    let notificationId: Int64?
    var id: String { uid }

    var sourceLabel: String {
        switch kind {
        case "meeting_task": return "会议 → 任务"
        case "mail_reply": return "邮件 → 回复"
        case "suggestion": return "对话建议"
        default: return "管家提议"
        }
    }

    var statusLabel: String {
        switch status {
        case "open": return "待处理"
        case "accepted": return "已采纳"
        case "dismissed": return "已忽略"
        case "rejected": return "已忽略"
        case "failed": return "执行失败"
        default: return status
        }
    }
}

/// AI 提议统一收件箱：一键看全部「管家主动提议 + 对话建议」，统一采纳/忽略。
/// 采纳后的执行（建任务 / 存回复草稿）仍走 WorkNotificationService 的同一套逻辑。
struct AIProposalInboxView: View {
    @EnvironmentObject private var remote: RemoteSession
    @State private var items: [RemoteInboxItem] = []
    @State private var busy = false
    @State private var error: String?
    @State private var showHandled = false

    private var pending: [RemoteInboxItem] { items.filter { $0.status == "open" } }
    private var handled: [RemoteInboxItem] { items.filter { $0.status != "open" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("AI 提议").font(DSFont.h3)
                Text("\(pending.count) 条待处理").font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("刷新") { Task { await load() } }.disabled(busy)
            }
            if let error {
                Text(error).font(DSFont.caption).foregroundStyle(DSColor.danger)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if items.isEmpty && !busy {
                        Text("暂无 AI 提议").font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                    }
                    if !pending.isEmpty {
                        ForEach(pending) { item in card(item) }
                    }
                    if !pending.isEmpty && pending.count == items.count && !busy {
                        Text("没有待处理的提议了").font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                    }
                    if !handled.isEmpty {
                        Button(showHandled ? "收起已处理（\(handled.count)）" : "查看已处理（\(handled.count)）") {
                            showHandled.toggle()
                        }
                        .buttonStyle(.plain)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.primary)
                        if showHandled {
                            ForEach(handled) { item in card(item) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(width: 460, height: 540)
        .task { await load() }
    }

    @ViewBuilder
    private func card(_ item: RemoteInboxItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.sourceLabel).font(DSFont.caption).foregroundStyle(DSColor.primary)
                Spacer()
                Text(item.statusLabel).font(DSFont.caption).foregroundStyle(DSColor.textMuted)
            }
            Text(item.title).font(DSFont.body)
            if let d = item.detail, !d.isEmpty {
                Text(d).font(DSFont.caption).foregroundStyle(DSColor.textMuted).lineLimit(3)
            }
            if let a = item.nextAction, !a.isEmpty {
                Text("下一步：" + a).font(DSFont.caption).foregroundStyle(DSColor.textMuted).lineLimit(2)
            }
            if item.status == "open" {
                HStack(spacing: 10) {
                    Button("忽略") { decide(item, accept: false) }.disabled(busy)
                    Button("采纳") { decide(item, accept: true) }.disabled(busy)
                    Spacer()
                }
                .padding(.top, 2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.65)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(V3Color.line, lineWidth: 1))
    }

    private func load() async {
        busy = true
        defer { busy = false }
        error = nil
        do { items = try await remote.aiInbox() }
        catch { self.error = RemoteSession.remoteErrorText(error) }
    }

    private func decide(_ item: RemoteInboxItem, accept: Bool) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await remote.decideInboxItem(item, accept: accept)
                await load()
            } catch {
                self.error = RemoteSession.remoteErrorText(error)
            }
        }
    }
}
