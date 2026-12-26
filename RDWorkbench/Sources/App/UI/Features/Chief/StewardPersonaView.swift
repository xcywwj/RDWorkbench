// 人设与记忆页（SOUL / USER / MEMORY 三份文档 + 自动沉淀的记忆条目）。
//
// 分层：UI/Features/Chief 的页面层，只做编辑与展示；文档读写走 StewardWorkspace.save
// （文件 + 库 + 同步指纹一起写，只写库会在下次启动被旧文件覆盖），
// 启动时的文件同步在 Service/AI/StewardWorkspace。改完立即对下一轮对话生效。
// 维护注意：三个文档的默认值在 StewardDocs（Service/AI/StewardMemory.swift），别在这里再抄一份。

import SwiftUI

struct StewardPersonaView: View {
    @EnvironmentObject var store: Store

    @State private var selected = "soul"
    @State private var draft = ""
    @State private var savedAt = ""
    /// 提示语防串台：只有最后一次 save 的计时器能清掉 savedAt
    @State private var savedToken = 0

    private let docs: [(key: String, name: String, icon: String, desc: String)] = [
        ("soul", "SOUL · 人格", "brain.head.profile", "我是谁、怎么说话、边界在哪"),
        ("user", "USER · 用户画像", "person.crop.circle", "服务对象是谁、偏好与工作方式"),
        ("memory", "MEMORY · 长期记忆", "books.vertical", "需要长期记住的事实与决定"),
    ]

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 12) {
                DSPageHeader(subtitle: "改完立即生效，下一轮对话就会带上")

                Text("文档")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
                    .padding(.top, 4)

                ForEach(docs, id: \.key) { d in
                    Button { switchTo(d.key) } label: {
                        HStack(spacing: 10) {
                            DSIconTile(systemName: d.icon,
                                       tint: selected == d.key ? DSColor.primary : DSColor.textMuted,
                                       soft: selected == d.key ? DSColor.primarySoft : DSColor.divider,
                                       size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name)
                                    .font(DSFont.bodyStrong)
                                    .foregroundStyle(DSColor.text)
                                Text(d.desc)
                                    .font(DSFont.caption)
                                    .foregroundStyle(DSColor.textTertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Text("\(store.doc(d.key).count)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(DSColor.textTertiary)
                        }
                        .padding(9)
                        .background(
                            RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                .fill(selected == d.key ? DSColor.primarySoft : DSColor.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                .stroke(selected == d.key ? DSColor.primary.opacity(0.45) : DSColor.borderSoft, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Divider().overlay(DSColor.divider).padding(.vertical, 4)

                HStack(spacing: 6) {
                    Image(systemName: "sparkles").font(.system(size: 10)).foregroundStyle(DSColor.accent)
                    Text("自动沉淀的记忆：\(store.stewardMemories.count) 条")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textMuted)
                }
                Text("每轮对话结束后，总管事会自己提炼事实/偏好/决定写进来，不需要你手动整理；不想要的条目在右侧删掉即可。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DSColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(minWidth: 260)

            VStack(alignment: .leading, spacing: 14) {
                DSCard(padding: DSPacingCompat.compact) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(docs.first { $0.key == selected }?.name ?? "文档")
                                .font(DSFont.h3)
                                .foregroundStyle(DSColor.text)
                            if isDirty {
                                Text("未保存")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(DSColor.warningText)
                                    .padding(.horizontal, 6)
                                    .frame(height: 16)
                                    .background(Capsule().fill(DSColor.warningSoft))
                            }
                            Spacer(minLength: 0)
                            if !savedAt.isEmpty {
                                Text(savedAt)
                                    .font(DSFont.caption)
                                    .foregroundStyle(DSColor.successText)
                            }
                            Button("还原默认") { restoreDefault() }
                                .buttonStyle(.dsSecondary)
                            Button("从文件载入") { reloadFromFile() }
                                .buttonStyle(.dsSecondary)
                                .help("用 ~/.rdworkbench_lw 里被外部编辑器改过的文件覆盖当前页（未保存的编辑会先写盘）")
                            Button("保存") { save() }
                                .buttonStyle(.dsPrimary)
                        }
                        TextEditor(text: $draft)
                            .font(.system(size: 12.5, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 240, maxHeight: .infinity)
                            .padding(10)
                            .background(DSColor.surfaceAlt)
                            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                                    .stroke(DSColor.border, lineWidth: 1)
                            )
                        Text("保存会同时写入 ~/.rdworkbench_lw/\(doc(of: selected).rawValue)，文件与库保持一致；换文档或离开页面时会自动保存未提交的改动。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(DSColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                DSCard(padding: DSPacingCompat.compact) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("记忆条目")
                                .font(DSFont.h3)
                                .foregroundStyle(DSColor.text)
                            Text("\(store.stewardMemories.count)")
                                .font(DSFont.micro)
                                .foregroundStyle(DSColor.textMuted)
                            Spacer(minLength: 0)
                            Text("按相关度注入，可删")
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.textTertiary)
                        }
                        Text("上面的 MEMORY 文档写稳定口径（手写）；这里是每轮对话自动沉淀的碎片记忆，只按当前问题挑少量注入，不会整份塞进上下文。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(DSColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        if store.stewardMemories.isEmpty {
                            EmptyHint(text: "还没有沉淀的记忆，聊几轮就有了", icon: "brain")
                        } else {
                            ScrollView {
                                VStack(spacing: 0) {
                                    ForEach(Array(store.stewardMemories.prefix(60).enumerated()), id: \.element.id) { idx, m in
                                        HStack(alignment: .top, spacing: 8) {
                                            Text(kindLabel(m.kind))
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(kindTint(m.kind))
                                                .padding(.horizontal, 6)
                                                .frame(height: 16)
                                                .background(Capsule().fill(kindSoft(m.kind)))
                                            Text(m.content)
                                                .font(DSFont.caption)
                                                .foregroundStyle(DSColor.textSecondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                            Spacer(minLength: 6)
                                            Text(StewardMemories.sourceLabel(m.source))
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(DSColor.textTertiary)
                                            Button {
                                                delete(m)
                                            } label: {
                                                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                                            }
                                            .buttonStyle(.plain)
                                            .foregroundStyle(DSColor.textTertiary)
                                            .help("删除这条记忆")
                                        }
                                        .padding(.vertical, 6)
                                        if idx < min(store.stewardMemories.count, 60) - 1 {
                                            Divider().overlay(DSColor.divider)
                                        }
                                    }
                                }
                            }
                            .frame(maxHeight: 200)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(minWidth: 460)
        }
        .background(DSColor.bg)
        .onAppear {
            // MEMORY.md 可能被渠道侧（手动「记住」/文件编辑）改过，先把库刷一遍再读草稿
            store.reloadSteward()
            switchTo("soul")
        }
        .onDisappear { flushDraft() }
    }

    private var isDirty: Bool { draft != store.doc(selected) }

    private func switchTo(_ key: String) {
        flushDraft()
        selected = key
        draft = store.doc(key)
        flash("")
    }

    /// 切换文档 / 离开页面前把未提交的草稿写盘：以前这里直接丢掉草稿，编辑内容静默消失
    private func flushDraft() {
        guard !draft.isEmpty, draft != store.doc(selected) else { return }
        _ = StewardWorkspace.save(doc(of: selected), draft, store: store)
    }

    private func save() {
        let ok = StewardWorkspace.save(doc(of: selected), draft, store: store)
        flash(ok ? "已保存" : "已存库（文件写入失败）")
    }

    private func restoreDefault() {
        draft = StewardWorkspace.defaultContent(doc(of: selected))
        // 还原默认本身就是一次明确操作：直接落盘，避免「点了没反应、离开又什么都没变」
        _ = StewardWorkspace.save(doc(of: selected), draft, store: store)
        flash("已还原默认")
    }

    /// 用磁盘文件覆盖页面：外部编辑器改过 SOUL/USER/MEMORY 后不用重启应用。
    /// 先把草稿写盘（用户在编辑器里的改动优先），再让同步逻辑把「文件改 → 库」走一遍。
    private func reloadFromFile() {
        flushDraft()
        StewardWorkspace.sync(store: store)
        draft = store.doc(selected)
        flash("已从文件载入")
    }

    private func delete(_ m: StewardMemory) {
        store.deleteMemory(m.id)
        // 文档里如果有同一条（手动记忆会追加进 MEMORY.md），一起清掉，否则下次启动又会被文件灌回来
        StewardWorkspace.removeMemory(content: m.content, store: store)
    }

    private func flash(_ text: String) {
        savedToken += 1
        let token = savedToken
        savedAt = text
        guard !text.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if savedToken == token { savedAt = "" }
        }
    }

    private func doc(of key: String) -> StewardWorkspace.Doc {
        switch key {
        case "user": return .user
        case "memory": return .memory
        default: return .soul
        }
    }

    private func kindLabel(_ k: String) -> String {
        switch k {
        case "pref": return "偏好"
        case "decision": return "决定"
        default: return "事实"
        }
    }
    private func kindTint(_ k: String) -> Color {
        switch k {
        case "pref": return DSColor.primary
        case "decision": return DSColor.warningText
        default: return DSColor.successText
        }
    }
    private func kindSoft(_ k: String) -> Color {
        switch k {
        case "pref": return DSColor.primarySoft
        case "decision": return DSColor.warningSoft
        default: return DSColor.successSoft
        }
    }
}
