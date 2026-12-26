// 技能运行面板（sheet）：输入本次要求，按技能步骤执行，边跑边显示执行轨迹与最终结论。
//
// 分层：UI/Features/Chief 的弹层，执行完全委托 SkillRunner（Service/AI/StewardSkillRunner.swift）。
// 维护注意：关面板会 cancel 后台 Task（SkillRunner 每轮都会检查取消，不再白烧 tokens）；
// 轨迹里的 ⛔️/⚠️/❌ 前缀决定颜色，改文案时留意配色分支；没有结论时必须给出失败落点，别留空白。

import SwiftUI

struct SkillRunSheet: View {
    let skill: StewardSkill
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var running = false
    @State private var step = ""
    @State private var output: SkillRunOutput?
    @State private var task: Task<Void, Never>?

    /// 这个技能跑起来大概是什么形态：有动作 → 动作循环；没有 → 单轮直答
    private var modeHint: String {
        let tools = StewardTools.knownTools(skill)
        if tools.isEmpty && skill.template.isEmpty { return "无动作 · 单轮直答" }
        if tools.isEmpty { return "仅模板素材 · 单轮直答" }
        return "可用动作：" + tools.map { StewardTools.label($0) }.joined(separator: " / ")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                DSIconTile(systemName: "bolt.fill", size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("运行技能 · \(skill.name)")
                        .font(DSFont.h3)
                        .foregroundStyle(DSColor.text)
                    Text(running ? (step.isEmpty ? "执行中…" : step) : modeHint)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(running ? "中止" : "关闭") { task?.cancel(); dismiss() }
                    .buttonStyle(.dsSecondary)
                    .help(running ? "中止本次执行（不计入运行留痕）" : "关闭面板")
            }
            .padding(16)
            Divider().overlay(DSColor.divider)

            VStack(alignment: .leading, spacing: 12) {
                TextField("这次的具体要求（可留空，按技能步骤完整跑一遍）", text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(DSFont.body)
                    .lineLimit(2...4)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DSColor.surfaceAlt))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(DSColor.borderSoft, lineWidth: 1))
                    .disabled(running)

                HStack(spacing: 8) {
                    Button {
                        start()
                    } label: {
                        if running {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("执行中…") }
                        } else {
                            Label(output == nil ? "开始执行" : "再跑一次", systemImage: "play.fill")
                        }
                    }
                    .buttonStyle(.dsPrimary)
                    .disabled(running)
                    if running {
                        Text("可点右上角「中止」停下")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textTertiary)
                    } else if let out = output {
                        HStack(spacing: 10) {
                            if !out.mode.isEmpty { metaText(out.mode) }
                            metaText("\(out.rounds) 轮")
                            if out.tokens > 0 { metaText("\(out.tokens) tokens") }
                            if out.duration > 0 { metaText(String(format: "%.1f s", out.duration)) }
                            if !out.usedTemplate.isEmpty { metaText("模板：" + out.usedTemplate) }
                        }
                    }
                    Spacer(minLength: 0)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let out = output {
                            if !out.trace.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("执行轨迹（\(out.trace.count) 步）")
                                        .font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
                                    ForEach(Array(out.trace.enumerated()), id: \.offset) { _, t in
                                        Text("- " + t)
                                            .font(.system(size: 11))
                                            .foregroundStyle(traceColor(t))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DSColor.surfaceAlt))
                            }
                            if out.ok {
                                DSCard(padding: 14) {
                                    MarkdownView(text: out.text)
                                }
                            } else {
                                // 没结论也要有落点：把最后一条轨迹与模型原始输出露出来，方便判断是模型问题还是配置问题
                                DSCard(padding: 14) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Label("本次没有产出结论", systemImage: "exclamationmark.triangle.fill")
                                            .font(DSFont.bodyStrong)
                                            .foregroundStyle(DSColor.warningText)
                                        Text(out.trace.last ?? "模型没有返回可用内容，可以再跑一次或调整技能步骤。")
                                            .font(DSFont.caption)
                                            .foregroundStyle(DSColor.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if let raw = out.rawRounds.last, !raw.isEmpty {
                                            Text("模型最后一轮输出（截断）")
                                                .font(.system(size: 10))
                                                .foregroundStyle(DSColor.textTertiary)
                                            Text(String(raw.prefix(500)))
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(DSColor.textMuted)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                        } else if !running {
                            EmptyHint(text: "还没跑过。点「开始执行」，技能会按步骤去调动作、拿数据、给结论", icon: "bolt.slash")
                        }
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 720, height: 580)
        .background(DSColor.bg)
        // 执行中不允许点遮罩 / ESC 关掉（关掉会丢轨迹），要停请点「中止」
        .interactiveDismissDisabled(running)
        .onDisappear { task?.cancel() }
    }

    private func metaText(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(DSColor.textTertiary)
    }

    private func traceColor(_ t: String) -> Color {
        if t.hasPrefix("❌") { return DSColor.dangerText }
        if t.hasPrefix("⛔️") { return DSColor.warningText }
        if t.hasPrefix("⚠️") || t.hasPrefix("ℹ️") || t.hasPrefix("⏭") { return DSColor.textMuted }
        return DSColor.textSecondary
    }

    private func start() {
        running = true
        step = ""
        output = nil
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        task = Task {
            let out = await SkillRunner.run(skill, input: text, store: store) { s in
                step = s
            }
            await MainActor.run {
                // 面板已经关掉（任务被取消）时不再回写，避免走到已销毁的视图状态
                if Task.isCancelled { return }
                output = out
                running = false
                step = ""
            }
        }
    }
}
