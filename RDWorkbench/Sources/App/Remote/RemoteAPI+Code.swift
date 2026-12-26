import Foundation

// 代码工作区 API：服务端 code_repo 配置 + 设备任务（sync/build/ide）。
// 约定：同步/编译/IDE 都是「服务端下发任务 → 本机 DeviceExecutor 执行 → 轮询 job」。
// 更新仓库走 PATCH 必须带 version；projectId 传 0 表示清空归属项目（服务端哨兵）。

extension RemoteAPI {

    // MARK: - 仓库配置

    func codeRepos() async throws -> [RemoteCodeRepo] {
        try await request("/api/v1/code/repos")
    }

    func createCodeRepo(name: String, projectId: Int64?, repoUrl: String, defaultBranch: String,
                        deviceId: String, localPath: String, buildCmd: String) async throws -> RemoteCodeRepo {
        struct Body: Encodable {
            let name: String
            let projectId: Int64?
            let repoUrl: String
            let defaultBranch: String
            let deviceId: String
            let localPath: String
            let buildCmd: String
        }
        let body = try JSONEncoder().encode(Body(
            name: name, projectId: projectId, repoUrl: repoUrl, defaultBranch: defaultBranch,
            deviceId: deviceId, localPath: localPath, buildCmd: buildCmd))
        return try await request("/api/v1/code/repos", method: "POST", body: body)
    }

    func updateCodeRepo(id: Int64, name: String, projectId: Int64?, repoUrl: String,
                        defaultBranch: String, deviceId: String, localPath: String,
                        buildCmd: String, version: Int64) async throws -> RemoteCodeRepo {
        struct Body: Encodable {
            let name: String
            /// 0 = 清空归属项目
            let projectId: Int64
            let repoUrl: String
            let defaultBranch: String
            let deviceId: String
            let localPath: String
            let buildCmd: String
            let version: Int64
        }
        let body = try JSONEncoder().encode(Body(
            name: name, projectId: projectId ?? 0, repoUrl: repoUrl, defaultBranch: defaultBranch,
            deviceId: deviceId, localPath: localPath, buildCmd: buildCmd, version: version))
        return try await request("/api/v1/code/repos/\(id)", method: "PATCH", body: body)
    }

    func deleteCodeRepo(id: Int64) async throws {
        try await requestNoContent("/api/v1/code/repos/\(id)", method: "DELETE")
    }

    /// 换目录：新增目录绑定（旧的进历史）→ 由调用方再触发 sync。
    func setCodeRepoDir(id: Int64, deviceId: String, localPath: String) async throws -> RemoteCodeRepo {
        struct Body: Encodable { let deviceId: String; let localPath: String }
        let body = try JSONEncoder().encode(Body(deviceId: deviceId, localPath: localPath))
        return try await request("/api/v1/code/repos/\(id)/dirs", method: "POST", body: body)
    }

    // MARK: - 下发本机任务

    func syncCodeRepo(id: Int64) async throws -> RemoteCodeDispatch {
        try await request("/api/v1/code/repos/\(id)/sync", method: "POST")
    }

    func buildCodeRepo(id: Int64) async throws -> RemoteCodeDispatch {
        try await request("/api/v1/code/repos/\(id)/build", method: "POST")
    }

    func openCodeIDE(id: Int64) async throws -> RemoteCodeDispatch {
        try await request("/api/v1/code/repos/\(id)/ide", method: "POST")
    }

    func codeJob(id: Int64) async throws -> RemoteCodeJob {
        try await request("/api/v1/devices/jobs/\(id)")
    }

    func devices() async throws -> [RemoteDeviceInfo] {
        try await request("/api/v1/devices")
    }
}
