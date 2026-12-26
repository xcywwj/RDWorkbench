import SwiftUI

struct WorkNotification: Decodable, Identifiable {
    let id: Int64
    let targetId: Int64
    let kind: String
    let title: String
    let createdAt: String
    let read: Bool

    var heading: String {
        switch kind {
        case "task_due": return "任务到期"
        case "meeting_soon": return "会议临近"
        case "mail_important", "mail_message": return "重要邮件"
        case "brief_morning": return "晨报"
        case "brief_evening": return "收工总结"
        case "proposal": return "管家建议"
        default: return "管家待确认"
        }
    }
}

struct WorkNotificationDetail: Decodable {
    let item: WorkNotification
    let content: String
    let status: String
    let startAt: String?

    var statusLabel: String {
        switch status {
        case "pending": return "待确认"
        case "approved": return "已确认"
        case "rejected": return "已忽略"
        case "failed": return "执行失败"
        case "open": return "待处理"
        case "accepted": return "已采纳"
        case "dismissed": return "已忽略"
        default: return status
        }
    }
}

struct WorkNotificationsView: View {
    @EnvironmentObject private var remote: RemoteSession
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var items: [WorkNotification] = []
    @State private var detail: WorkNotificationDetail?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if detail != nil {
                    Button { detail = nil; error = nil; Task { await load() } } label: {
                        Label("返回通知", systemImage: "chevron.left").labelStyle(.iconOnly)
                    }
                }
                Text(detail?.item.heading ?? "通知中心").font(DSFont.h3)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                else if detail == nil { Button("刷新") { Task { await load() } } }
            }
            if let error { Text(error).font(DSFont.caption).foregroundStyle(DSColor.danger) }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let detail {
                        Text(detail.item.title).font(DSFont.h3)
                        if !detail.status.isEmpty { Text(detail.statusLabel).foregroundStyle(DSColor.textMuted) }
                        if let date = detail.startAt {
                            Text(detail.item.kind == "task_due" ? "截止 \(date.prefix(10))" : DateUtil.relative(date))
                                .foregroundStyle(DSColor.textMuted)
                        }
                        Text(detail.content).textSelection(.enabled)
                        if detail.item.kind == "confirmation" && detail.status == "pending" {
                            HStack {
                                Button("忽略") { decide(detail, approve: false) }
                                Button("确认执行") { decide(detail, approve: true) }
                            }
                            .disabled(busy)
                        }
                        if detail.item.kind == "proposal" {
                            if detail.status == "open" {
                                HStack {
                                    Button("忽略") { decideProposal(detail, accept: false) }
                                    Button("采纳") { decideProposal(detail, accept: true) }
                                }
                                .disabled(busy)
                            }
                            Button {
                                handOffToAgent(detail)
                            } label: {
                                Label("交给管家办", systemImage: "sparkles")
                            }
                            .disabled(busy)
                        }
                    } else if items.isEmpty && !busy && error == nil {
                        Text("暂无通知").foregroundStyle(DSColor.textMuted)
                    } else {
                        ForEach(items) { item in
                            Button { Task { await open(item.id) } } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.read ? item.heading : "未读 · \(item.heading)")
                                        .font(DSFont.caption).foregroundStyle(DSColor.primary)
                                    Text(item.title).font(DSFont.body)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(width: 380, height: 410)
        .task { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        error = nil
        do { items = try await remote.workNotifications() }
        catch { self.error = RemoteSession.remoteErrorText(error) }
    }

    private func open(_ id: Int64) async {
        busy = true
        defer { busy = false }
        error = nil
        do { detail = try await remote.openWorkNotification(id) }
        catch { self.error = RemoteSession.remoteErrorText(error) }
    }

    private func decide(_ detail: WorkNotificationDetail, approve: Bool) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                _ = try await remote.decide(id: detail.item.targetId, approve: approve)
                await open(detail.item.id)
            } catch {
                self.error = RemoteSession.remoteErrorText(error)
            }
        }
    }

    private func decideProposal(_ detail: WorkNotificationDetail, accept: Bool) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await remote.decideProposal(notificationId: detail.item.id, accept: accept)
                await open(detail.item.id)
            } catch {
                self.error = RemoteSession.remoteErrorText(error)
            }
        }
    }

    private func handOffToAgent(_ detail: WorkNotificationDetail) {
        app.chatContext = ChatContext(
            type: "",
            id: 0,
            label: "管家建议",
            prefill: "请帮我处理这条管家建议：\n\(detail.item.title)\n\(detail.content)")
        app.requestedModule = .hermes
        dismiss()
    }
}
