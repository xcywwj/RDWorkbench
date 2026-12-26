// AI 服务配置 sheet：服务地址 / API Key / 默认模型 / max_tokens，外加连测试与拉模型列表。
//
// 分层：UI/Features/Agents 的配置层，读写都走 AIClient.loadConfig / saveConfig（存本地库，不进源码）。
// 维护注意：点「测试连接」「拉取模型」会先 save()，别把校验逻辑绕开这里直接写库；
// max_tokens 对推理模型很关键，默认值与提示文案改动前先看 AIClient 的 emptyResponse 说明。

import SwiftUI

struct AIServiceConfig: View {
    @Environment(\.dismiss) private var dismiss
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var model = ""
    @State private var maxTokens = 4096
    @State private var result = ""
    @State private var testing = false
    @State private var models: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            Text("AI 服务配置").font(DSFont.h3).frame(maxWidth: .infinity, alignment: .leading).padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FormRow("服务地址") { TextField("http://host/v1", text: $baseURL).wbTextField() }
                    FormRowVertical("API Key（只存本机数据库，不写入源码）") { SecureField("sk-...", text: $apiKey).wbTextField() }
                    FormRow("默认模型") {
                        HStack {
                            Picker("", selection: $model) {
                                if models.isEmpty { Text(model.isEmpty ? "未获取" : model).tag(model) }
                                ForEach(models, id: \.self) { Text($0).tag($0) }
                            }.pickerStyle(.menu).labelsHidden().frame(width: 220)
                            Button("拉取可用模型") { Task { await loadModels() } }
                        }
                    }
                    FormRow("最大输出 tokens") {
                        Stepper("\(maxTokens)", value: $maxTokens, in: 512...16384, step: 512)
                    }
                    Text("走 Hermes 的 agent 会带完整上下文；建议 max_tokens ≥4096，返回为空时先调大。")
                        .font(.system(size: 11.5)).foregroundStyle(DSColor.textTertiary)
                    if !result.isEmpty {
                        Text(result).font(.system(size: 12)).foregroundStyle(result.hasPrefix("✅") ? DSColor.successText : DSColor.dangerText)
                    }
                }
                .padding(20)
            }
            Divider()
            HStack {
                Button("取消") { dismiss() }.buttonStyle(.dsSecondary).keyboardShortcut(.cancelAction)
                Spacer()
                Button(testing ? "测试中…" : "测试连接") { Task { await test() } }.disabled(testing)
                Button("保存") {
                    save()
                    dismiss()
                }
                .buttonStyle(.dsPrimary)
            }
            .padding(20)
        }
        .frame(width: 560, height: 500)
        .background(DSColor.surface)
        .onAppear { apply(AIClient.loadConfig()) }
    }

    private func apply(_ c: AIConfig) {
        baseURL = c.baseURL; apiKey = c.apiKey; model = c.model; maxTokens = c.maxTokens
    }

    private func save() {
        var c = AIConfig(); c.baseURL = baseURL; c.apiKey = apiKey; c.model = model; c.maxTokens = maxTokens
        AIClient.saveConfig(c)
    }

    private func test() async {
        save()
        testing = true; result = "连接中…"
        let r = await AIClient.testConnection()
        await MainActor.run { result = r; testing = false }
    }

    private func loadModels() async {
        save()
        do {
            let list = try await AIClient.fetchModels()
            await MainActor.run { models = list; result = list.isEmpty ? "未拉到模型列表" : "可用模型：\(list.joined(separator: "、"))" }
        } catch {
            await MainActor.run { result = "❌ \(error.localizedDescription)" }
        }
    }
}
