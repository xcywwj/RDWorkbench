import SwiftUI

// 飞书配置（服务端 feishu_config）：保存即写数据库，凭据加密。
// 长连接/机器人收发后续在服务端接；客户端只负责配置与展示。

struct FeishuServerConfigCard: View {
    @EnvironmentObject var remote: RemoteSession

    @State private var appId = ""
    @State private var appSecret = ""
    @State private var chatMap = ""
    @State private var enabled = true
    @State private var hasSecret = false
    @State private var message = ""
    @State private var saving = false
    @State private var loaded = false

    var body: some View {
        V3SettingsCard("飞书", subtitle: "配置保存到服务端数据库；凭据加密，接口不回传明文") {
                HStack(spacing: 10) {
                    Text("App ID").font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                        .frame(width: 78, alignment: .leading)
                    TextField("cli_xxxxxxxx", text: $appId).wbTextField()
                }
                HStack(spacing: 10) {
                    Text("App Secret").font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                        .frame(width: 78, alignment: .leading)
                    SecureField(hasSecret ? "已配置，留空不修改" : "App Secret", text: $appSecret).wbTextField()
                }
                HStack(spacing: 10) {
                    Text("群会话").font(DSFont.caption).foregroundStyle(DSColor.textMuted)
                        .frame(width: 78, alignment: .leading)
                    TextField("chat_id 映射（JSON，可留空）", text: $chatMap).wbTextField()
                }
                HStack(spacing: 12) {
                    Toggle("启用飞书通道", isOn: $enabled).toggleStyle(.switch)
                    V3Button(saving ? "保存中…" : "保存到服务端", kind: .primary) { save() }
                        .disabled(saving || !remote.isLoggedIn)
                }
                if !message.isEmpty {
                    Text(message).font(V3Font.caption).foregroundStyle(V3Color.text3)
                }
                Text("长连接与消息收发在服务端实现，客户端不再本地起飞书长连接。")
                    .font(V3Font.caption).foregroundStyle(V3Color.text3)
        }
        .task { await load() }
    }

    private func load() async {
        guard !loaded, remote.isLoggedIn else { return }
        loaded = true
        if let cfg = try? await remote.feishuConfig() {
            appId = cfg.appId ?? ""
            chatMap = cfg.chatMap ?? ""
            hasSecret = cfg.hasAppSecret ?? false
            enabled = (cfg.enabled ?? 0) == 1
        }
    }

    private func save() {
        saving = true
        message = ""
        Task {
            do {
                let cfg = try await remote.saveFeishuConfig(
                    appId: appId, appSecret: appSecret, chatMap: chatMap,
                    enabled: enabled ? 1 : 0)
                hasSecret = cfg.hasAppSecret ?? false
                appSecret = ""
                message = "已保存到服务端数据库"
            } catch {
                message = "保存失败：\(error.localizedDescription)"
            }
            saving = false
        }
    }
}
