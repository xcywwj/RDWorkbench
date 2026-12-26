// 设置页「Hermes / AI」卡片：配置 AI 服务地址/Key，并提供从 Hermes 读取、向 Hermes 导入。
//
// 导入（导出到 Hermes）会写 ~/.hermes 的 .env、config.yaml、skills，并重启 gateway；
// 只适用于 Hermes 在本机、且 config.yaml 还没有 mcp_servers 顶层键的情况。

import Foundation
import SwiftUI

struct HermesConfigCard: View {
    @State private var config = AIClient.loadConfig()
    @State private var status = HermesIntegration.status()
    @State private var bridgePath = HermesConfigCard.defaultBridge
    @State private var workspace = HermesConfigCard.defaultWorkspace
    @State private var showAdvanced = false
    @State private var showAIConfig = false
    @State private var confirmImport = false
    @State private var busy = false
    @State private var message = ""
    @State private var healthy: Bool?

    var body: some View {
        DSCard {
            VStack(alignment: .leading, spacing: 12) {
                DSSectionHeader(title: "Hermes / AI", caption: "App 的生成统一走 Hermes API；换 Hermes 时在这里导入/读取")

                VStack(spacing: 0) {
                    InfoRow(label: "服务地址", value: config.baseURL)
                    Divider().overlay(DSColor.divider)
                    InfoRow(label: "模型", value: config.model)
                    Divider().overlay(DSColor.divider)
                    InfoRow(label: "会话", value: config.sessionID.isEmpty ? "未设置" : config.sessionID)
                    Divider().overlay(DSColor.divider)
                    InfoRow(label: "API Key", value: config.apiKey.isEmpty ? "未配置" : "已配置")
                    Divider().overlay(DSColor.divider)
                    InfoRow(label: "Hermes 网关", value: healthyText)
                    Divider().overlay(DSColor.divider)
                    InfoRow(label: "Hermes 配置", value: hermesStatusText)
                }

                HStack(spacing: 10) {
                    Button("配置 AI 服务") { showAIConfig = true }
                        .buttonStyle(.dsSecondary)
                    Button(busy ? "处理中…" : "从 Hermes 读取") { importFromHermes() }
                        .buttonStyle(.dsSecondary)
                        .disabled(busy)
                    Button("导入到 Hermes") { confirmImport = true }
                        .buttonStyle(.dsPrimary)
                        .disabled(busy || !FileManager.default.fileExists(atPath: bridgePath))
                    Spacer(minLength: 0)
                }

                DisclosureGroup("高级：MCP 桥路径 / 工作区", isExpanded: $showAdvanced) {
                    VStack(spacing: 8) {
                        FormRow("MCP 桥") {
                            TextField("/path/to/hermes-workbench-mcp/server.mjs", text: $bridgePath)
                                .wbTextField()
                        }
                        FormRow("工作区") {
                            TextField("/Users/.../DEV/gongzuo", text: $workspace)
                                .wbTextField()
                        }
                    }
                    .padding(.top, 8)
                }

                if !message.isEmpty {
                    Text(message)
                        .font(DSFont.caption)
                        .foregroundStyle(message.hasPrefix("✅") ? DSColor.successText : DSColor.dangerText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("导入只写入 API server、workbench/workbench-admin MCP 与技能文件；已有 mcp_servers 时不会覆盖，需手动合并。")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { refresh() }
        .sheet(isPresented: $showAIConfig) {
            AIServiceConfig()
        }
        .alert("导入到 Hermes？", isPresented: $confirmImport) {
            Button("导入", role: .destructive) { exportToHermes() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会写入 ~/.hermes 的 .env / config.yaml / skills，并重启 gateway。已有配置会先备份。")
        }
    }

    private var healthyText: String {
        switch healthy {
        case .some(true): return "✅ 可连接"
        case .some(false): return "❌ 不可连接"
        case .none: return "检测中…"
        }
    }

    private var hermesStatusText: String {
        var parts: [String] = []
        if status.envExists { parts.append("env") }
        if !status.apiKey.isEmpty { parts.append("key") }
        if status.hasWorkbenchMCP && status.hasAdminMCP { parts.append("MCP 已配置") }
        else if status.configExists { parts.append("MCP 未配置") }
        if status.skillExists { parts.append("技能已装") }
        return parts.isEmpty ? "未发现 Hermes" : parts.joined(separator: " · ")
    }

    private func refresh() {
        config = AIClient.loadConfig()
        status = HermesIntegration.status()
        Task {
            let result = await AIClient.testConnection()
            await MainActor.run { healthy = result.hasPrefix("✅") }
        }
    }

    private func importFromHermes() {
        busy = true
        message = ""
        Task {
            do {
                let cfg = try HermesIntegration.aiConfigFromHermes()
                await MainActor.run {
                    AIClient.saveConfig(cfg)
                    config = cfg
                    status = HermesIntegration.status()
                    message = "✅ 已从 Hermes 读取地址与 Key"
                    busy = false
                }
            } catch {
                await MainActor.run {
                    message = "❌ \(error.localizedDescription)"
                    busy = false
                }
            }
        }
    }

    private func exportToHermes() {
        busy = true
        message = ""
        Task {
            do {
                let summary = try HermesIntegration.exportToHermes(bridgePath: bridgePath, workspace: workspace)
                // 导出后立刻把 App 侧配置指向这个 Hermes
                let cfg = try HermesIntegration.aiConfigFromHermes()
                await MainActor.run {
                    AIClient.saveConfig(cfg)
                    config = cfg
                    status = HermesIntegration.status()
                    message = "✅ \(summary)"
                    busy = false
                }
            } catch {
                await MainActor.run {
                    message = "❌ \(error.localizedDescription)"
                    busy = false
                }
            }
        }
    }

    private static var defaultWorkspace: String {
        NSHomeDirectory() + "/DEV/gongzuo"
    }

    private static var defaultBridge: String {
        let candidates = [
            NSHomeDirectory() + "/DEV/gongzuo/hermes-workbench-mcp/server.mjs",
            NSHomeDirectory() + "/DEV/gongzuo/RDWorkbench/hermes-workbench-mcp/server.mjs",
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? candidates[0]
    }
}
