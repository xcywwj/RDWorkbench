// 总管事的会话侧栏：新建 / 搜索 / 按时间分组 / 重命名 / 删除。
//
// 分层：UI/Features/Chief 的展示层，会话数据与会话切换都在 Store 和 ChiefAgentView 里，
// 这里只把用户操作通过回调抛上去（重命名弹窗留在主视图，因为它是页面级 alert）。
// 维护注意：分组口径（今天 / 最近 7 天 / 更早）在 groupKey 里，改动会影响历史会话的归类；
// 宽度 216 是设计稿定的，收起展开由主视图的 showSessions 控制。

import SwiftUI

struct ChiefSessionSidebar: View {
    @EnvironmentObject var store: Store

    @Binding var searchText: String
    @Binding var renaming: ChatSession?
    @Binding var renameText: String

    let onNewSession: () -> Void
    let onSwitch: (ChatSession) -> Void
    let onDelete: (ChatSession) -> Void

    private var filteredSessions: [ChatSession] {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return store.chatSessions }
        return store.searchChatSessions(q)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { onNewSession() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        Text("新对话").font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(DSColor.primary))
                }
                .buttonStyle(.plain)
                .help("新建会话（⌘N）")
                TextField("搜索会话", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5))
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(DSColor.surface))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(DSColor.borderSoft, lineWidth: 1))
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 4)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 1) {
                    if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                        ForEach(["今天", "最近 7 天", "更早"], id: \.self) { g in
                            let items = store.chatSessions.filter { groupKey($0.updatedAt) == g }
                            if !items.isEmpty { sessionGroup(g, items) }
                        }
                    } else {
                        if filteredSessions.isEmpty {
                            VStack(spacing: 4) {
                                Text("没有匹配的会话")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(DSColor.textSecondary)
                                Text("换个关键词试试，或新建一个会话")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(DSColor.textMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 24)
                        } else {
                            sessionGroup("搜索结果", filteredSessions)
                        }
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .frame(width: 216)
        .frame(maxHeight: .infinity)
        .background(DSColor.surfaceAlt)
        .overlay(alignment: .trailing) {
            Rectangle().fill(DSColor.divider).frame(width: 1)
        }
    }

    private func sessionGroup(_ title: String, _ items: [ChatSession]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(DSColor.textMuted)
                .padding(.leading, 10)
                .padding(.top, 8)
                .padding(.bottom, 2)
            ForEach(items) { sessionRow($0) }
        }
    }

    private func sessionRow(_ s: ChatSession) -> some View {
        let active = s.id == store.activeChatId
        return HStack(spacing: 0) {
            if active {
                Rectangle().fill(DSColor.primary).frame(width: 2).padding(.vertical, 5)
            }
            Text(s.title)
                .font(.system(size: 11, weight: active ? .medium : .regular))
                .foregroundStyle(active ? DSColor.primary : DSColor.text)
                .lineLimit(1)
                .padding(.leading, active ? 8 : 10)
            Spacer(minLength: 4)
            // 飞书通道进来的会话带一个渠道徽标：否则和本地会话长得一样，用户会以为
            // 机器人的对话没被记录（真实踩过这个坑）
            if let channel = s.channelLabel {
                Text(channel)
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(DSColor.infoText)
                    .padding(.horizontal, 4)
                    .frame(height: 14)
                    .background(RoundedRectangle(cornerRadius: 4).fill(DSColor.infoSoft))
                    .padding(.trailing, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 28)
        .background {
            if active {
                RoundedRectangle(cornerRadius: 6).fill(DSColor.primarySoft)
            }
        }
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture { onSwitch(s) }
        .contextMenu {
            Button("重命名") {
                renaming = s
                renameText = s.title
            }
            Button("删除会话", role: .destructive) { onDelete(s) }
        }
    }

    /// 按最近更新时间归组：今天 / 最近 7 天 / 更早
    private func groupKey(_ updatedAt: String) -> String {
        guard let d = DateUtil.parse(updatedAt) else { return "更早" }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "今天" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day ?? 99
        return days <= 7 ? "最近 7 天" : "更早"
    }
}
