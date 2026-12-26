// Hermes 集成：从/向本机 Hermes 导入导出工作台需要的配置。
//
// 目录约定（与 Hermes 官方一致）：
//   ~/.hermes/.env          API_SERVER_ENABLED / API_SERVER_KEY
//   ~/.hermes/config.yaml   mcp_servers.workbench / workbench-admin
//   ~/.hermes/skills/workbench/SKILL.md
//
// 维护注意：
// - 导出前必须备份 .env / config.yaml；
// - 只在 config.yaml 还没有 mcp_servers 顶层键时自动追加，已有配置时明确报错，绝不覆盖；
// - 不在 Swift 里解析 YAML：只做「检查 + 追加」，避免把用户注释与格式写坏；
// - 重启 gateway 只在真实 HOME 下执行，测试可传 restart=false。

import Foundation
import Darwin

enum HermesIntegration {
    struct Status {
        var home: String = ""
        var envExists = false
        var apiKey = ""
        var apiServerEnabled = false
        var configExists = false
        var hasWorkbenchMCP = false
        var hasAdminMCP = false
        var skillExists = false
        var gatewayHealth = false
    }

    enum IntegrationError: LocalizedError {
        case noEnv
        case noKey
        case configHasOtherMCP
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .noEnv: return "没有找到 ~/.hermes/.env，请先安装/启动 Hermes。"
            case .noKey: return "Hermes 的 .env 里没有 API_SERVER_KEY，无法导入。"
            case .configHasOtherMCP: return "config.yaml 已经有 mcp_servers 配置，但缺少工作台条目；为避免覆盖，请先手动合并。"
            case .writeFailed(let file): return "写入失败：\(file)"
            }
        }
    }

    // MARK: 路径

    static var realHome: String { NSHomeDirectory() + "/.hermes" }

    static func envPath(_ home: String) -> String { home + "/.env" }
    static func configPath(_ home: String) -> String { home + "/config.yaml" }
    static func skillPath(_ home: String) -> String { home + "/skills/workbench/SKILL.md" }

    // MARK: 读取状态

    static func status(home: String = realHome) -> Status {
        var s = Status()
        s.home = home
        let fm = FileManager.default
        s.envExists = fm.fileExists(atPath: envPath(home))
        s.configExists = fm.fileExists(atPath: configPath(home))
        s.skillExists = fm.fileExists(atPath: skillPath(home))

        let env = readEnv(home)
        s.apiKey = env["API_SERVER_KEY"] ?? ""
        s.apiServerEnabled = (env["API_SERVER_ENABLED"] ?? "").lowercased() == "true"

        if let config = try? String(contentsOfFile: configPath(home), encoding: .utf8) {
            s.hasWorkbenchMCP = config.contains("workbench:")
            s.hasAdminMCP = config.contains("workbench-admin:")
        }
        return s
    }

    static func readAPIKey(home: String = realHome) -> String? {
        let key = readEnv(home)["API_SERVER_KEY"] ?? ""
        return key.isEmpty ? nil : key
    }

    /// 生成 App 侧的 AI 配置（不落库，由调用方保存）。
    static func aiConfigFromHermes(home: String = realHome) throws -> AIConfig {
        guard FileManager.default.fileExists(atPath: envPath(home)) else { throw IntegrationError.noEnv }
        guard let key = readAPIKey(home: home), !key.isEmpty else { throw IntegrationError.noKey }
        var config = AIConfig()
        config.baseURL = "http://127.0.0.1:8642/v1"
        config.model = "hermes-agent"
        config.sessionID = "workbench-app"
        config.apiKey = key
        return config
    }

    // MARK: 导出（写入新的 Hermes）

    /// 把工作台需要的 API server / MCP / 技能写进 Hermes。
    /// - Parameters:
    ///   - bridgePath: hermes-workbench-mcp/server.mjs 的绝对路径
    ///   - workspace: 工作台工作区（读 .wops.json）
    ///   - restart: 是否重启 gateway（测试传 false）
    @discardableResult
    static func exportToHermes(bridgePath: String,
                               workspace: String,
                               home: String = realHome,
                               restart: Bool = true) throws -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: envPath(home)) else { throw IntegrationError.noEnv }
        try fm.createDirectory(atPath: home + "/skills/workbench", withIntermediateDirectories: true)

        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let envBackup = envPath(home) + ".bak-\(stamp)"
        let cfgBackup = configPath(home) + ".bak-\(stamp)"

        // 1) .env：确保 API server 开启，key 缺失就生成
        let envText = (try? String(contentsOfFile: envPath(home), encoding: .utf8)) ?? ""
        try? envText.write(toFile: envBackup, atomically: true, encoding: .utf8)
        var env = parseEnv(envText)
        if env["API_SERVER_ENABLED"]?.lowercased() != "true" {
            env["API_SERVER_ENABLED"] = "true"
        }
        if (env["API_SERVER_KEY"] ?? "").count < 16 {
            env["API_SERVER_KEY"] = randomKey()
        }
        let newEnv = renderEnv(env, original: envText)
        guard (try? newEnv.write(toFile: envPath(home), atomically: true, encoding: .utf8)) != nil else {
            throw IntegrationError.writeFailed(envPath(home))
        }

        // 2) config.yaml：只在没有 mcp_servers 顶层键时追加
        var configText = (try? String(contentsOfFile: configPath(home), encoding: .utf8)) ?? ""
        try? configText.write(toFile: cfgBackup, atomically: true, encoding: .utf8)
        let hasMCPSection = configText.split(separator: "\n").contains { $0.hasPrefix("mcp_servers:") }
        if hasMCPSection {
            if !(configText.contains("workbench:") && configText.contains("workbench-admin:")) {
                throw IntegrationError.configHasOtherMCP
            }
        } else {
            let block = """
            # =============================================================================
            # 工作台操作手（由 RDWorkbench 导入）· \(stamp)
            # workbench：读 + 安全写；workbench-admin：删除（trust untrusted）
            # =============================================================================
            mcp_servers:
              workbench:
                command: "/usr/local/bin/node"
                args: ["\(bridgePath)", "--role", "full"]
                env:
                  WOPS_WORKSPACE: "\(workspace)"
                trust: full
                timeout: 120
              workbench-admin:
                command: "/usr/local/bin/node"
                args: ["\(bridgePath)", "--role", "admin"]
                env:
                  WOPS_WORKSPACE: "\(workspace)"
                trust: untrusted
                timeout: 120

            """
            configText += "\n" + block
            guard (try? configText.write(toFile: configPath(home), atomically: true, encoding: .utf8)) != nil else {
                throw IntegrationError.writeFailed(configPath(home))
            }
        }

        // 3) 技能：不存在才写，避免覆盖用户改过的版本
        if !fm.fileExists(atPath: skillPath(home)) {
            guard (try? skillText.write(toFile: skillPath(home), atomically: true, encoding: .utf8)) != nil else {
                throw IntegrationError.writeFailed(skillPath(home))
            }
        }

        if restart && home == realHome {
            restartGateway()
        }

        return "已写入 \(home)：API server、MCP（workbench/admin）、技能。备份：*.bak-\(stamp)"
    }

    // MARK: 内部

    private static func readEnv(_ home: String) -> [String: String] {
        guard let text = try? String(contentsOfFile: envPath(home), encoding: .utf8) else { return [:] }
        return parseEnv(text)
    }

    private static func parseEnv(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("#"), let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: eq)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !key.isEmpty { out[key] = value }
        }
        return out
    }

    /// 保留原文件的行与注释，只替换/追加两个键。
    private static func renderEnv(_ values: [String: String], original: String) -> String {
        var lines = original.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while lines.last?.isEmpty == true { lines.removeLast() }
        var seen = Set<String>()
        for key in ["API_SERVER_ENABLED", "API_SERVER_KEY"] {
            guard let value = values[key] else { continue }
            if let index = lines.firstIndex(where: {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix("\(key)=")
            }) {
                lines[index] = "\(key)=\(value)"
                seen.insert(key)
            }
        }
        for key in ["API_SERVER_ENABLED", "API_SERVER_KEY"] where !seen.contains(key) {
            if let value = values[key] { lines.append("\(key)=\(value)") }
        }
        return lines.joined(separator: "\n")
    }

    private static func randomKey() -> String {
        let raw = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
        return String(raw.prefix(48))
    }

    private static func restartGateway() {
        let uid = getuid()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["kickstart", "-k", "gui/\(uid)/ai.hermes.gateway"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    private static let skillText = """
    ---
    name: workbench
    description: 操作「研发管理工作台」（RDWorkbench）：查项目/任务/汇报，建任务、改状态、写汇报。用户提到工作台、任务、待办、看板、项目进度、日报周报时使用。
    version: 1.0.0
    ---

    # 工作台操作约定

    - 先看再动：先 `mcp__workbench__overview` 或 `list_tasks`，再改。
    - 默认项目是「工作台」；用户点名别的项目时传 `project`。
    - 写入后复述 id、标题、改了哪些字段。
    - 删除必须用户明确同意，再调 `mcp__workbench_admin__delete_task`（先不带 confirm 拿快照，再带 confirm）。
    - 不查 meta 表，不读凭据。
    """
}
