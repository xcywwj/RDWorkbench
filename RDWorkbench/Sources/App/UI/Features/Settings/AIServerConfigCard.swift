import SwiftUI

// AI 配置（服务端 ai_config）：设置里保存即写数据库，Agent 运行时从数据库读。
// 不再读 application.yml / 本地 meta。

struct AIServerConfigCard: View {
    @EnvironmentObject var remote: RemoteSession

    @State private var baseURL = ""
    @State private var model = ""
    @State private var apiKey = ""
    @State private var hasKey = false
    @State private var message = ""
    @State private var saving = false
    @State private var loaded = false

    var body: some View {
        V3SettingsCard("AI 模型", subtitle: "保存到服务端数据库；AI 对话/生成统一走这里的配置") {
                HStack(spacing: 10) {
                    TextField("服务地址，如 https://api.deepseek.com/v1", text: $baseURL)
                        .wbTextField()
                    TextField("模型，如 deepseek-v4-flash", text: $model)
                        .wbTextField()
                        .frame(width: 220)
                }

                HStack(spacing: 10) {
                    SecureField(hasKey ? "API Key（已配置，留空不修改）" : "API Key", text: $apiKey)
                        .wbTextField()
                    V3Button(saving ? "保存中…" : "保存到服务端", kind: .primary) { save() }
                        .disabled(saving || !remote.isLoggedIn)
                }

                HStack(spacing: 12) {
                    Label(hasKey ? "API Key 已配置" : "API Key 未配置",
                          systemImage: hasKey ? "checkmark.seal" : "exclamationmark.triangle")
                        .font(DSFont.caption)
                        .foregroundStyle(hasKey ? DSColor.textSecondary : .orange)
                    if !remote.isLoggedIn {
                        Text("请先在「服务端连接」登录").font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
                    }
                }

                if !message.isEmpty {
                    Text(message).font(V3Font.caption).foregroundStyle(V3Color.text3)
                }
        }
        .task { await load() }
    }

    private func load() async {
        guard !loaded, remote.isLoggedIn else { return }
        loaded = true
        if let cfg = await remote.aiConfig() {
            baseURL = cfg.baseUrl ?? ""
            model = cfg.model ?? ""
            hasKey = cfg.hasApiKey ?? false
        }
    }

    private func save() {
        saving = true
        message = ""
        Task {
            do {
                let cfg = try await remote.saveAIConfig(baseUrl: baseURL, model: model, apiKey: apiKey)
                hasKey = cfg.hasApiKey ?? false
                apiKey = ""
                message = "已保存到服务端数据库，AI 立即生效"
            } catch {
                message = "保存失败：\(error.localizedDescription)"
            }
            saving = false
        }
    }
}
