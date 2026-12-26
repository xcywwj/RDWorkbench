// 总管事对话的「消息行」：ChiefMsg 与用户气泡 / 助手气泡 / 思考过程 / 选项卡 / 动作确认卡。
//
// 分层：UI/Features/Chief 的展示层，只吃 @State 快照与回调，不持有业务状态。
// 维护注意：气泡的文案、间距、配色是设计稿逐字定的，别在拆分后顺手「优化」；
// ChatBottomKey 供主视图判断「是否贴底」，拆文件后只能是 internal。

import SwiftUI

struct ChiefMsg: Identifiable {
    /// 可从外部指定 id：流式更新靠它定位消息（id 对不上则更新全部静默失效）
    var id = UUID()
    let role: String          // "user" / "assistant"
    var text: String
    var thinking: String = ""   // 模型的思考过程（默认收起，点开可看）
    var actions: [ChiefAction] = []
    /// 选项卡：模型信息不足时给出的可选答案，点一下即作答
    var options: [String] = []
}

/// 用户气泡：靠右、主色底
struct ChiefUserBubble: View {
    let text: String

    var body: some View {
        HStack(alignment: .top) {
            Spacer(minLength: 60)
            Text(text)
                .font(DSFont.body)
                .foregroundStyle(.white)
                .textSelection(.enabled)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DSColor.primary))
        }
    }
}

/// 思考过程：默认收成一条静态提示（不跳字），点一下才展开实时思考内容
private struct ChiefThinkingDisclosure: View {
    let thinking: String
    /// 正在生成且还没有正文时，标题显示「思考中…」并带转圈
    let active: Bool
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 7) {
                    if active {
                        ProgressView().controlSize(.mini).frame(width: 12, height: 12)
                    } else {
                        Image(systemName: "brain")
                            .font(.system(size: 10))
                            .foregroundStyle(DSColor.textTertiary)
                    }
                    Text(active ? "思考中…" : "思考过程")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textTertiary)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(DSColor.textMuted)
                    if !expanded && !thinking.isEmpty {
                        Text(active ? "点开查看" : "点开回看")
                            .font(.system(size: 10))
                            .foregroundStyle(DSColor.textMuted)
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Capsule().fill(DSColor.surfaceAlt))
                .overlay(Capsule().stroke(DSColor.borderSoft, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            if expanded {
                ScrollView {
                    Text(thinking.isEmpty ? "（暂无思考内容）" : thinking)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DSColor.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 150)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DSColor.surfaceAlt))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(DSColor.borderSoft, lineWidth: 1)
                )
            }
        }
        .padding(.vertical, 2)
    }
}

/// 助手气泡：头像 + 正文 Markdown + 动作卡 + 选项卡
struct ChiefAssistantBubble: View {
    let message: ChiefMsg
    let running: Bool
    @Binding var thinkingExpanded: Bool
    /// 动作 ID → 执行回执（展示在动作卡上）
    let actionStates: [UUID: String]
    /// 是否是最后一条消息：决定选项卡能不能点
    let isLast: Bool
    let onExecute: (ChiefAction) -> Void
    let onIgnore: (ChiefAction) -> Void
    let onSend: (String) -> Void
    let onFocusInput: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            DSIconTile(systemName: "wand.and.stars", size: 30)
            VStack(alignment: .leading, spacing: 10) {
                if !message.thinking.isEmpty || (running && message.text.isEmpty) {
                    ChiefThinkingDisclosure(thinking: message.thinking,
                                            active: running && message.text.isEmpty,
                                            expanded: $thinkingExpanded)
                }
                if !message.text.isEmpty {
                    MarkdownView(text: message.text)
                }
                ForEach(message.actions) { action in
                    ChiefActionCard(action: action,
                                    result: actionStates[action.id],
                                    running: running,
                                    onExecute: { onExecute(action) },
                                    onIgnore: { onIgnore(action) })
                }
                if !message.options.isEmpty {
                    ChiefOptionChips(options: message.options,
                                     isActive: isLast && !running,
                                     onSelect: onSend,
                                     onCustom: onFocusInput)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DSColor.surfaceAlt))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(DSColor.borderSoft, lineWidth: 1))
            Spacer(minLength: 40)
        }
    }
}

/// 选项卡（模型信息不足时给的候选答案）：只有最后一条消息可点
private struct ChiefOptionChips: View {
    let options: [String]
    let isActive: Bool
    let onSelect: (String) -> Void
    let onCustom: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isActive {
                Text("选一个，或直接说你的答案")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DSColor.textMuted)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options, id: \.self) { opt in
                        Button { onSelect(opt) } label: {
                            Text(opt)
                                .font(.system(size: 12))
                                .foregroundStyle(isActive ? DSColor.primary : DSColor.textTertiary)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(Capsule().fill(isActive ? DSColor.primarySoft : DSColor.surfaceAlt))
                                .overlay(Capsule().stroke(isActive ? DSColor.primary.opacity(0.22) : DSColor.borderSoft, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(!isActive)
                    }
                    if isActive {
                        Button {
                            onCustom()
                        } label: {
                            Text("自定义…")
                                .font(.system(size: 12))
                                .foregroundStyle(DSColor.textSecondary)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(Capsule().fill(DSColor.surface))
                                .overlay(Capsule().stroke(DSColor.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("在输入框里自己写答案")
                    }
                }
            }
        }
    }
}

/// 动作确认卡：确认类动作必须用户点「执行」才落库
private struct ChiefActionCard: View {
    let action: ChiefAction
    let result: String?
    let running: Bool
    let onExecute: () -> Void
    let onIgnore: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "bolt.circle")
                .font(.system(size: 14))
                .foregroundStyle(DSColor.accent)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    DSTag(text: action.label, tone: .info)
                    Text(action.summary)
                        .font(DSFont.body)
                        .foregroundStyle(DSColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let result {
                    Text(result)
                        .font(DSFont.caption)
                        .foregroundStyle(result.hasPrefix("✅") ? DSColor.successText
                                         : (result.hasPrefix("❌") ? DSColor.dangerText : DSColor.textMuted))
                }
            }
            Spacer(minLength: 0)
            if result == nil {
                HStack(spacing: 8) {
                    Button("执行") { onExecute() }
                        .buttonStyle(.dsPrimary)
                        .disabled(running)
                    Button("忽略") { onIgnore() }
                        .buttonStyle(.dsSecondary)
                        .disabled(running)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous).fill(DSColor.accentSoft.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: DSRadius.tile, style: .continuous).stroke(DSColor.borderSoft, lineWidth: 1))
    }
}

/// 底部标记在滚动视口坐标系里的位置，用来判断聊天是否贴着最新一条
struct ChatBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
