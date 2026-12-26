// 总管事的输入大卡片：输入框 + 快捷指令弹层 + 新建任务/写邮件入口 + 发送/停止。
//
// 分层：UI/Features/Chief 的展示层，输入内容、发送动作、焦点都由主视图持有，这里只做绑定。
// 维护注意：回车发送由主视图的键盘监听统一处理（中文输入法候选未落字时会放行），
// 这里只负责按钮；卡片底色 #F4F5F7 与圆角 18 是设计稿值，别跟着系统风格改。

import SwiftUI

struct ChiefChatInputCard: View {
    @EnvironmentObject var store: Store

    @Binding var input: String
    @Binding var showCommandPicker: Bool

    /// 状态行（进度/错误提示），只读
    let statusLine: String
    let running: Bool
    let compact: Bool
    /// 当前模式下的推荐项（标题、图标、预填文案）
    let activePrompts: [(String, String, String)]

    let onSend: () -> Void
    let onSendText: (String) -> Void
    let onStop: () -> Void
    let onPrefill: (String) -> Void
    let onNewSession: () -> Void
    var inputFocused: FocusState<Bool>.Binding

    /// 输入大卡片底色（设计稿 #F4F5F7）
    private let inputCardBg = Color(red: 0.957, green: 0.961, blue: 0.969)

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !running
    }

    var body: some View {
        VStack(spacing: 5) {
            if !statusLine.isEmpty {
                Text(statusLine)
                    .font(DSFont.caption)
                    .foregroundStyle(statusLine.hasPrefix("❌") ? DSColor.dangerText : DSColor.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, compact ? 16 : DSSpacing.pagePadding)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    TextField("今天帮你做些什么？", text: $input, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(DSFont.body)
                        .lineLimit(1...5)
                        .focused(inputFocused)
                    if input.isEmpty {
                        Text("@ 添加上下文，/ 调用技能与指令")
                            .font(.system(size: 11))
                            .foregroundStyle(DSColor.textMuted)
                    }
                }
                HStack(spacing: 14) {
                    Menu {
                        Button("新建会话") { onNewSession() }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("新建会话（⌘N）")

                    Button { showCommandPicker = true } label: {
                        Text("快捷指令").font(.system(size: 11.5)).foregroundStyle(DSColor.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showCommandPicker, arrowEdge: .bottom) { commandPicker }

                    Button { onPrefill("帮我创建一个任务：") } label: {
                        Text("新建任务").font(.system(size: 11.5)).foregroundStyle(DSColor.textSecondary)
                    }
                    .buttonStyle(.plain)

                    Button { onPrefill("帮我写一封邮件：") } label: {
                        Text("写邮件").font(.system(size: 11.5)).foregroundStyle(DSColor.textSecondary)
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)

                    if running {
                        Button {
                            onStop()
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(DSColor.text)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(DSColor.border))
                        }
                        .buttonStyle(.plain)
                        .help("停止生成")
                    } else {
                        Button { onSend() } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(canSend ? DSColor.primary : DSColor.border))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSend)
                        .help("发送（↩）")
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 11)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(inputCardBg))

            Text("回车发送 · Shift+回车换行 · 会话自动保存")
                .font(.system(size: 9.5))
                .foregroundStyle(DSColor.textMuted)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, compact ? 14 : DSSpacing.pagePadding)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    /// 快捷指令弹层：当前模式的推荐 + 技能库里启用的技能
    private var commandPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("快捷指令")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textMuted)
                .padding(.bottom, 2)
            ForEach(activePrompts, id: \.0) { qp in
                Button {
                    showCommandPicker = false
                    onSendText(qp.2)
                } label: {
                    Label(qp.0, systemImage: qp.1)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DSColor.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            let skills = store.stewardSkills.filter { $0.enabled == 1 }
            if !skills.isEmpty {
                Divider().padding(.vertical, 3)
                Text("技能库")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textMuted)
                    .padding(.bottom, 2)
                ForEach(skills.prefix(12)) { s in
                    Button {
                        showCommandPicker = false
                        onSendText("执行技能《\(s.name)》，输入：")
                    } label: {
                        Label(s.name, systemImage: "bolt")
                            .font(.system(size: 11.5))
                            .foregroundStyle(DSColor.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .frame(width: 260)
    }
}
