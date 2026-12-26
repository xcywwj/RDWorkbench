import SwiftUI

// 操作记录弹窗：某台服务器上执行过的命令（手动 / AI 采集 / AI 报告），支持本地搜索与清空。
// 数据来源：Store.commands(for:limit:)（本机 SQLite，全部在本地）。
// 维护注意：退出码 < 0 表示「持久会话里执行、没有单条退出码」，展示成「会话」，
//          不要当失败处理（颜色走 success 分支）。

// MARK: - 操作记录

struct ServerHistorySheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let server: ServerItem
    @State private var keyword = ""

    private var rows: [ServerCommand] {
        let base = store.commands(for: server.id, limit: 200)
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return base }
        return base.filter { $0.command.localizedCaseInsensitiveContains(kw) || $0.output.localizedCaseInsensitiveContains(kw) }
    }

    private func sourceLabel(_ s: String) -> String {
        switch s {
        case "ai": return "AI 采集"
        case "ai-report": return "AI 报告"
        case "agent": return "Agent"
        default: return "手动"
        }
    }

    private func sourceTone(_ s: String) -> (text: Color, soft: Color) {
        switch s {
        case "ai", "ai-report": return (DSColor.primaryHover, DSColor.primarySoft)
        case "agent": return (DSColor.infoText, DSColor.infoSoft)
        default: return (DSColor.textMuted, DSColor.divider)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("操作记录").font(DSFont.h3).foregroundStyle(DSColor.text)
                    Text("\(server.name) · 共 \(store.commands(for: server.id, limit: 999).count) 条 · 全部存于本地")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textMuted)
                }
                Spacer()
                TextField("搜索命令或输出", text: $keyword)
                    .wbTextField()
                    .frame(width: 200)
                Button {
                    store.clearServerCommands(server.id)
                } label: {
                    Label("清空", systemImage: "trash")
                }
                .buttonStyle(.dsSecondary)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DSColor.textTertiary)
                        .frame(width: 30, height: 30)
                        .background(DSColor.surfaceAlt)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(DSColor.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
            .padding(.horizontal, 24)
            .frame(height: 68)
            Rectangle().fill(DSColor.divider).frame(height: 1)

            if rows.isEmpty {
                DSEmptyState(systemName: "clock", title: "还没有操作记录",
                             message: "在终端里输入命令，或在「AI 运维」点 Agent 生成报告，记录都会自动写入这里。")
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { c in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text(sourceLabel(c.source))
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(sourceTone(c.source).text)
                                        .padding(.horizontal, 5)
                                        .frame(height: 16)
                                        .background(sourceTone(c.source).soft)
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    Text(c.command)
                                        .font(DSFont.mono)
                                        .foregroundStyle(DSColor.text)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(c.exitCode < 0 ? "会话" : "退出码 \(c.exitCode)")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(c.exitCode == 0 || c.exitCode < 0 ? DSColor.successText : DSColor.dangerText)
                                    Text(String(format: "%.1fs", c.duration))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(DSColor.textTertiary)
                                    Text(c.createdAt)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(DSColor.textTertiary)
                                }
                                if !c.output.isEmpty {
                                    Text(c.output)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(DSColor.textMuted)
                                        .lineLimit(3)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            Rectangle().fill(DSColor.divider).frame(height: 1)
                        }
                    }
                }
            }
        }
        .frame(width: 820, height: 560)
        .background(DSColor.surface)
    }
}
