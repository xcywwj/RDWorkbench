import Foundation

// 代码工作区模型：服务端 code_repo（Git 配置 + 本地目录 + 同步/构建快照）。
// 服务端负责存配置与结果；git / 编译 / 启动 OpenIDEA 都在本机 DeviceExecutor 里执行。

struct RemoteCodeRepo: Codable, Identifiable, Equatable {
    let id: Int64
    let orgId: Int64?
    let projectId: Int64?
    let name: String
    let repoUrl: String?
    let defaultBranch: String?
    let deviceId: String
    let localPath: String
    let buildCmd: String?
    /// unknown 未同步 / ok 正常 / missing 本地目录缺失 / error 出错
    let status: String
    let branch: String?
    let headSha: String?
    let headSubject: String?
    let dirtyCount: Int?
    let ahead: Int?
    let behind: Int?
    let lastSyncAt: String?
    let lastSyncMessage: String?
    let lastBuildAt: String?
    let lastBuildOk: Bool?
    let lastBuildMessage: String?
    let lastBuildOutput: String?
    let ideUrl: String?
    let ideUpdatedAt: String?
    let version: Int64
    let createdAt: String?
    let updatedAt: String?
    let dirHistory: [RemoteCodeDir]?

    var isMissing: Bool { status == "missing" }
    var isOK: Bool { status == "ok" }
    var shortSha: String { String((headSha ?? "").prefix(8)) }
    var buildCommand: String { buildCmd ?? "" }

    var statusText: String {
        switch status {
        case "ok": return "正常"
        case "missing": return "本地目录缺失"
        case "error": return "出错"
        default: return "未同步"
        }
    }
}

struct RemoteCodeDir: Codable, Identifiable, Equatable {
    let id: Int64?
    let deviceId: String
    let path: String
    let active: Bool?
    let addedAt: String?
    let retiredAt: String?

    var key: String { "\(id ?? 0)-\(path)" }
}

struct RemoteCodeDispatch: Codable, Equatable {
    let jobId: Int64
    let repo: RemoteCodeRepo
}

struct RemoteCodeJob: Codable, Equatable {
    let id: Int64
    let deviceId: String?
    let tool: String?
    let status: String
    let result: String?
    let createdAt: String?
    let finishedAt: String?

    var isDone: Bool { status == "succeeded" || status == "failed" }
}

struct RemoteDeviceInfo: Codable, Identifiable, Equatable {
    let id: Int64
    let deviceId: String
    let name: String?
    let clientType: String?
    let capabilities: String?
    let status: Int?
    let lastSeen: String?

    var isOnline: Bool { status == 1 }
    var displayName: String {
        let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? deviceId : "\(n)（\(deviceId)）"
    }
}

/// 设备任务结果 JSON 的宽松解析：job.result 是字符串形式的 JSON，字段随工具不同。
enum CodeJobResult {
    static func json(_ raw: String?) -> [String: Any] {
        guard let raw, let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    /// 结果摘要：优先 message，其次把原始文本截短，避免把整段 JSON 直接糊在卡片上。
    static func summary(_ raw: String?) -> String {
        let obj = json(raw)
        if let m = obj["message"] as? String, !m.isEmpty { return m }
        let t = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "无输出" : String(t.prefix(200))
    }
}
