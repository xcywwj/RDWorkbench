import SwiftUI

// MARK: - 新建自定义邮件 Agent sheet
//
// 职责：填名称 / 标识 / 提示词，创建一个 category=邮件中心 的 Agent，执行入口出现在 AI 助手页。
// 位置：UI/Features/Mail 展示层；落库走 store.saveAgent，标识重复要就地提示。
// 注意：slug 是 Agent 的唯一标识，留空会按时间戳生成 mail-custom-xxxx，别改成随机 UUID（提示词与日志按 slug 关联）。

struct MailNewAgentSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var slug = ""
    @State private var prompt = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("新建邮件 Agent").font(DSFont.h3).foregroundStyle(DSColor.text)
            Text("自定义触发条件写在提示词里，运行入口出现在「AI 助手」页，可在那里手工执行。")
                .font(DSFont.caption).foregroundStyle(DSColor.textTertiary)

            TextField("名称，如：发票归档", text: $name).textFieldStyle(.roundedBorder)
            TextField("标识（英文小写，如 invoice-archive）", text: $slug).textFieldStyle(.roundedBorder)
            Text("提示词").font(DSFont.caption).foregroundStyle(DSColor.textSecondary)
            TextEditor(text: $prompt)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DSColor.surfaceAlt))
                .frame(minHeight: 180)

            if !message.isEmpty {
                Text(message).font(DSFont.caption).foregroundStyle(DSColor.dangerText)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(.dsSecondary)
                Button("创建") { create() }.buttonStyle(.dsPrimary)
                    .disabled(name.isEmpty || prompt.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560, height: 520)
        .background(DSColor.surface)
    }

    private func create() {
        let s = slug.isEmpty ? "mail-custom-\(Int(Date().timeIntervalSince1970) % 10000)" : slug
        if store.agent(slug: s) != nil {
            message = "标识已存在，换一个"
            return
        }
        store.saveAgent(AgentItem(name: name, slug: s, icon: "envelope.badge", category: "邮件中心",
                                  enabled: 1, model: "", prompt: prompt, template: "{{input}}"))
        store.addMailLog(slug: "mail-custom", title: "新建 Agent：\(name)", detail: "已写入 AI 助手列表")
        dismiss()
    }
}
