// Agent 新建 / 编辑表单（sheet）。
//
// 分层：UI/Features/Agents 的编辑层，只负责把表单值拼回 AgentItem 交给调用方保存。
// 维护注意：运维模块多出「卡片说明 / 采集命令」两个字段，保存时按 isOps 决定是否清空模板；
// 这里的占位符提示（{{context}} / {{input}}）必须和 AgentRunner 的替换逻辑保持一致。

import SwiftUI

struct AgentEditor: View {
    @Binding var item: AgentItem
    let onSave: (AgentItem) -> Void
    let onCancel: () -> Void

    @State private var name = ""
    @State private var icon = ""
    @State private var category = ""
    @State private var model = ""
    @State private var prompt = ""
    @State private var template = ""
    @State private var module = "office"
    @State private var hint = ""
    @State private var commands = ""

    private let icons = ["cpu", "doc.text.magnifyingglass", "doc.richtext", "arrow.triangle.branch", "mic", "person.badge.clock", "leaf", "bolt",
                         "server.rack", "checkmark.shield", "lock.shield", "bolt.fill", "envelope", "paperplane"]

    private var isOps: Bool { module == "ops" }

    var body: some View {
        VStack(spacing: 0) {
            Text(item.id == 0 ? "新建 Agent" : "编辑 Agent").font(DSFont.h3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FormRow("名称") { TextField("如：发布前检查", text: $name).wbTextField() }
                    FormRow("归属模块") {
                        Picker("", selection: $module) {
                            Text("办公").tag("office")
                            Text("邮件").tag("mail")
                            Text("运维").tag("ops")
                        }.pickerStyle(.segmented).labelsHidden()
                    }
                    FormRow("图标") {
                        Picker("", selection: $icon) {
                            ForEach(icons, id: \.self) { i in Image(systemName: i).tag(i) }
                        }.pickerStyle(.menu).frame(width: 120)
                    }
                    FormRow(isOps ? "分类" : "分类") { TextField("如：研发质量", text: $category).wbTextField() }
                    if isOps {
                        FormRow("卡片说明") { TextField("显示在运维卡片上的一句话用途", text: $hint).wbTextField() }
                        FormRowVertical("采集命令（一行一条，留空表示不连服务器的本地动作）") {
                            TextEditor(text: $commands).font(.system(size: 12, design: .monospaced)).frame(height: 130)
                                .dsTextArea()
                        }
                        Text("命令在 AI 运维里以一次性 SSH 会话执行，输出只喂给模型分析，不会进你的终端。")
                            .font(.system(size: 11.5)).foregroundStyle(DSColor.textTertiary)
                    }
                    FormRowVertical("指定模型（留空则用服务配置里的默认模型）") {
                        TextField("hermes-agent", text: $model).wbTextField()
                    }
                    FormRowVertical(isOps ? "分析提示词（决定报告结构与判断口径）" : "角色设定 / 系统提示词") {
                        TextEditor(text: $prompt).font(.system(size: 12.5)).frame(height: 170)
                            .dsTextArea()
                    }
                    if !isOps {
                        FormRowVertical("用户提示词模板（可用 {{context}} 与 {{input}} 两个占位符）") {
                            TextEditor(text: $template).font(.system(size: 12.5)).frame(height: 80)
                                .dsTextArea()
                        }
                    }
                    Text("提示：明确输出格式、要求「信息不足时不要编造」，效果最好。走 Hermes 时建议 max_tokens ≥4096；返回为空先调大它。")
                        .font(.system(size: 11.5)).foregroundStyle(DSColor.textTertiary)
                }
                .padding(20)
            }
            Divider()
            HStack {
                Button("取消") { onCancel() }.buttonStyle(.dsSecondary).keyboardShortcut(.cancelAction)
                Spacer()
                Button("保存") {
                    var a = item
                    a.name = name.isEmpty ? "未命名 Agent" : name
                    a.icon = icon.isEmpty ? (isOps ? "server.rack" : "cpu") : icon
                    a.category = category.isEmpty ? (isOps ? "运维巡检" : "自定义") : category
                    a.model = model; a.prompt = prompt; a.module = module
                    a.hint = hint; a.commands = commands
                    a.template = isOps ? "" : template
                    onSave(a); onCancel()
                }
                .buttonStyle(.dsPrimary)
            }
            .padding(20)
        }
        .frame(width: 620, height: 700)
        .background(DSColor.surface)
        .onAppear {
            name = item.name; icon = item.icon; category = item.category
            model = item.model; prompt = item.prompt; template = item.template
            module = item.module; hint = item.hint; commands = item.commands
        }
    }
}
