import SwiftUI

// AI 对话（远程）：SSE 流式渲染 + 确认卡。
// 从「设置 → 服务端连接」打开；独立页面留给后续导航改造。

struct RemoteAgentChatView: View {
    @EnvironmentObject var remote: RemoteSession
    @Environment(\.dismiss) private var dismiss

    @State private var input = ""
    @State private var lines: [Line] = []
    @State private var thinking = ""
    @State private var confirm: ConfirmBox?
    @State private var sessionId: Int64?
    @State private var busy = false

    struct Line: Identifiable {
        var id = UUID()
        let role: String
        var text: String
    }

    struct ConfirmBox: Identifiable {
        let id: Int64
        let tool: String
        let args: String
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("AI 对话").font(.headline)
                Spacer()
                Text(remote.statusText).font(.caption).foregroundStyle(.secondary)
                Button("关闭") { dismiss() }
            }
            .padding(14)
            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !thinking.isEmpty {
                            Text(thinking)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.gray.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        ForEach(lines) { line in
                            bubble(line)
                        }
                        if let confirm {
                            confirmCard(confirm)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: lines.count) { _ in
                    if let last = lines.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            Divider()
            HStack(spacing: 10) {
                TextField("问点什么，例如：列出当前项目 / 把任务 3 标记为进行中", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { send() }
                Button("发送") { send() }
                    .disabled(busy || input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(minWidth: 620, minHeight: 540)
    }

    private func bubble(_ line: Line) -> some View {
        HStack {
            if line.role == "user" { Spacer(minLength: 40) }
            Text(line.text.isEmpty ? "…" : line.text)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .padding(10)
                .background(background(line.role))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            if line.role != "user" { Spacer(minLength: 40) }
        }
        .id(line.id)
    }

    private func background(_ role: String) -> Color {
        switch role {
        case "user": return Color.accentColor.opacity(0.16)
        case "system": return Color.clear
        default: return Color.gray.opacity(0.12)
        }
    }

    private func confirmCard(_ box: ConfirmBox) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("需要确认：\(box.tool)").font(.subheadline).bold().foregroundStyle(.orange)
            Text(box.args).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                Button("执行") { decide(box.id, true) }
                Button("忽略") { decide(box.id, false) }
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func decide(_ id: Int64, _ approve: Bool) {
        Task {
            do {
                let result = try await remote.decide(id: id, approve: approve)
                lines.append(Line(role: "system", text: result.result))
            } catch {
                lines.append(Line(role: "system", text: "操作失败：\(error.localizedDescription)"))
            }
            confirm = nil
        }
    }

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        input = ""
        lines.append(Line(role: "user", text: text))
        let reply = Line(role: "assistant", text: "")
        lines.append(reply)
        thinking = ""
        busy = true

        Task {
            do {
                for try await event in remote.agentStream(message: text, sessionId: sessionId, model: nil) {
                    switch event.name {
                    case "session":
                        sessionId = int64(event.payload["id"])
                    case "thinking":
                        thinking += string(event.payload["text"])
                    case "delta":
                        append(string(event.payload["text"]), to: reply.id)
                    case "tool":
                        let name = string(event.payload["name"])
                        lines.insert(Line(role: "system", text: "调用工具 \(name)"), at: max(0, lines.count - 1))
                    case "confirm.required":
                        confirm = ConfirmBox(id: int64(event.payload["id"]) ?? 0,
                                             tool: string(event.payload["tool"]),
                                             args: string(event.payload["arguments"]))
                    case "error":
                        set("出错了：\(string(event.payload["message"]))", to: reply.id)
                    default:
                        break
                    }
                }
            } catch {
                set("失败：\(error.localizedDescription)", to: reply.id)
            }
            busy = false
        }
    }

    private func append(_ text: String, to id: UUID) {
        guard let idx = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[idx].text += text
    }

    private func set(_ text: String, to id: UUID) {
        guard let idx = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[idx].text = text
    }

    private func int64(_ value: Any?) -> Int64? {
        (value as? NSNumber)?.int64Value
    }

    private func string(_ value: Any?) -> String {
        value as? String ?? ""
    }
}
