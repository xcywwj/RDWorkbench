import SwiftUI

// 设置页「飞书」卡片：配置应用凭证并维持长连接，让总管事能在飞书单聊 / 群里收发消息。
// 数据来源：FeishuService（连接状态、最近收到消息时间）与本地 meta 表里的 appId / appSecret。
// 维护注意：凭证只存本机数据库；改了开关要点「保存并连接」才生效，只改开关不会自动重连。
//          autoConfirm 决定写操作是直接执行还是先发「确认卡」——这是权限边界，别顺手改成默认执行。

// MARK: - 飞书通道
//
// App 凭证在飞书开放平台 → 开发者后台，长连接模式收发消息，凭证只存本机 meta 表。
// 前置：开放平台开启机器人 + 订阅「接收消息 im.message.receive_v1」事件（长连接方式）；
// 回复消息需要开通「获取与发送单聊、群组消息」权限。

struct FeishuCard: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var svc = FeishuService.shared

    @State private var appId = ""
    @State private var appSecret = ""
    @State private var enabled = false
    @State private var autoConfirm = false
    @State private var loaded = false
    @State private var message = ""
    @State private var messageOk = true
    @State private var busy = false

    var body: some View {
        DSCard {
            VStack(alignment: .leading, spacing: 12) {
                DSSectionHeader(title: "飞书", caption: "总管事的飞书通道 · 长连接收发消息")

                VStack(spacing: 0) {
                    InfoRow(label: "连接状态", value: stateText)
                    Divider().overlay(DSColor.divider)
                    InfoRow(label: "最近收到消息", value: svc.lastMessageAt.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short) } ?? "暂无")
                }

                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Text("App ID").font(DSFont.caption).foregroundStyle(DSColor.textMuted).frame(width: 88, alignment: .leading)
                        TextField("cli_xxxxxxxx", text: $appId).wbTextField()
                    }
                    HStack(spacing: 10) {
                        Text("App Secret").font(DSFont.caption).foregroundStyle(DSColor.textMuted).frame(width: 88, alignment: .leading)
                        SecureField("应用密钥", text: $appSecret).wbTextField()
                    }
                }

                HStack(spacing: 12) {
                    Toggle("", isOn: $enabled).toggleStyle(.switch).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启用飞书通道").font(DSFont.body).foregroundStyle(DSColor.text)
                        Text("应用运行期间保持长连接；飞书单聊 / 群里@机器人 发消息，总管事直接处理并回复")
                            .font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 12) {
                    Toggle("", isOn: $autoConfirm).toggleStyle(.switch).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("写入动作自动执行").font(DSFont.body).foregroundStyle(DSColor.text)
                        Text("关闭时写操作发「确认卡」到会话里，点「执行」才落库（手机也能确认）；开启后建任务、改状态等会直接执行——对话或邮件内容可能诱导模型出动作，除你确实不在电脑前，建议保持关闭")
                            .font(DSFont.caption).foregroundStyle(DSColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 10) {
                    Button("保存并连接") { saveAndConnect() }
                        .buttonStyle(.dsPrimary)
                        .disabled(busy)
                    Button(enabled ? "断开连接" : "测试连接") {
                        enabled ? disconnect() : runTest()
                    }
                    .buttonStyle(.dsSecondary)
                    .disabled(busy)
                    Spacer(minLength: 0)
                }

                if !message.isEmpty {
                    Text(message)
                        .font(DSFont.caption)
                        .foregroundStyle(messageOk ? DSColor.successText : DSColor.dangerText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let err = stateError, !err.isEmpty {
                    Text("⚠️ \(err)")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("前置配置：飞书开放平台开启机器人能力，事件订阅选「长连接」并订阅「接收消息 im.message.receive_v1」；回复消息需开通「获取与发送单聊、群组消息」权限。")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let c = FeishuService.loadConfig()
            appId = c.appId
            appSecret = c.appSecret
            enabled = c.enabled
            autoConfirm = c.autoConfirm
        }
    }

    private var stateText: String {
        switch svc.state {
        case .idle: return "未连接"
        case .connecting: return "连接中…"
        case .connected: return "✅ 已连接（长连接保持中）"
        case .error(let e): return "❌ 连接异常：\(e)"
        }
    }

    private var stateError: String? {
        if case .error(let e) = svc.state { return e }
        return nil
    }

    private func saveAndConnect() {
        message = ""
        var c = FeishuService.loadConfig()
        c.appId = appId
        c.appSecret = appSecret
        c.enabled = enabled
        c.autoConfirm = autoConfirm
        FeishuService.saveConfig(c)
        guard !appId.isEmpty, !appSecret.isEmpty else {
            messageOk = false
            message = "❌ App ID 与 App Secret 都要填"
            return
        }
        if enabled {
            svc.stop()
            svc.start(store: store)
            messageOk = true
            message = "已保存，正在建立长连接…"
        } else {
            messageOk = true
            message = "✅ 已保存（当前未启用，开关打开后点「保存并连接」生效）"
        }
    }

    private func disconnect() {
        svc.stop()
        messageOk = true
        message = "已断开长连接"
    }

    private func runTest() {
        busy = true
        var c = FeishuService.loadConfig()
        c.appId = appId
        c.appSecret = appSecret
        FeishuService.saveConfig(c)
        Task {
            let r = await svc.testConnection()
            busy = false
            messageOk = r.hasPrefix("✅")
            message = r
        }
    }
}
