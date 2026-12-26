import SwiftUI

// 设置 · 服务端连接卡片。
// 数据源只有在线服务端一种：业务数据统一从服务端读写，不再提供本地 SQLite 模式。
// 视觉：v3 玻璃面板（V3SettingsCard）+ V3 按钮。

struct SettingsServerCard: View {
    @EnvironmentObject var remote: RemoteSession

    @State private var username = "admin"
    @State private var password = ""
    @State private var message = ""
    @State private var showChat = false

    var body: some View {
        V3SettingsCard("服务端连接", subtitle: "登录后数据由在线服务端统一保存，三端共享") {
            HStack(spacing: 10) {
                TextField("http://127.0.0.1:18080", text: $remote.baseURL)
                    .wbTextField()
                V3Button("测试连接", kind: .secondary) {
                    Task {
                        await remote.testConnection()
                        message = remote.lastError ?? "连接正常，服务端在线"
                    }
                }
                .disabled(remote.busy)
            }

            Text("数据只保存在在线服务端，桌面端与鸿蒙端读写同一份数据；Git 与 SSH 在本机执行。")
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 16) {
                Label(remote.statusText, systemImage: remote.isLoggedIn ? "wifi" : "wifi.slash")
                    .font(V3Font.caption)
                    .foregroundStyle(remote.isLoggedIn ? V3Color.success : V3Color.text3)
                Text("空间：\(remote.orgName)")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                if remote.device.connected {
                    Text("设备执行器：在线")
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                }
            }

            if let stats = remote.stats {
                Text("知识库：\(stats.documents) 篇文档 / \(stats.chunks) 个切片")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
            }

            if remote.isLoggedIn {
                HStack(spacing: 8) {
                    V3Button("打开 AI 对话", kind: .secondary) { showChat = true }
                    V3Button("设置入库", kind: .secondary) {
                        Task {
                            await remote.pushSettings()
                            message = "本地设置已写入服务端"
                        }
                    }
                    V3Button("从服务端读回", kind: .secondary) {
                        Task {
                            await remote.pullSettings()
                            message = "已从服务端读回设置（重启后生效）"
                        }
                    }
                    V3Button("刷新数据", kind: .secondary) {
                        Task {
                            await remote.refresh()
                            message = remote.lastError ?? "已刷新"
                        }
                    }
                    V3Button("退出登录", kind: .secondary) {
                        Task {
                            await remote.logout()
                            message = "已退出服务端"
                        }
                    }
                }
                .disabled(remote.busy)
            } else {
                HStack(spacing: 10) {
                    TextField("用户名", text: $username)
                        .wbTextField()
                        .frame(width: 140)
                    SecureField("密码", text: $password)
                        .wbTextField()
                        .frame(width: 160)
                    V3Button("登录", kind: .primary) {
                        Task {
                            await remote.login(username: username, password: password)
                            message = remote.isLoggedIn ? "登录成功" : (remote.lastError ?? "登录失败")
                        }
                    }
                    .disabled(remote.busy || username.isEmpty || password.isEmpty)
                }
            }

            if let error = remote.lastError, !error.isEmpty {
                Text(error)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.danger)
            }
            if !message.isEmpty {
                Text(message)
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
            }
        }
        .sheet(isPresented: $showChat) {
            RemoteAgentChatView()
                .environmentObject(remote)
        }
    }
}
