// Store 的运维中心读写：服务器配置、命令执行记录，以及终端 / SFTP 用到的展示辅助。
//
// 密码与私钥只在落库前过 SecretVault.seal、读出时 open，库里不留明文；
// 这里不探活：status 只在用户主动连接或手动测试后由调用方回写（updateServerStatus），
// 所以别把服务器列表当实时监控用。
//
import Foundation

// MARK: - Store 运维中心读写

extension Store {

    func reloadServers() {
        servers = DB.shared.query("SELECT * FROM servers WHERE org_id=\(currentOrgId) ORDER BY id").map { r in
            ServerItem(
                id: Int64(r["id"] ?? "0") ?? 0,
                name: r["name"] ?? "",
                host: r["host"] ?? "",
                port: Int(r["port"] ?? "22") ?? 22,
                user: r["user"] ?? "root",
                password: SecretVault.open(r["password"] ?? ""),
                privateKey: SecretVault.open(r["private_key"] ?? ""),
                identity: r["identity"] ?? "",
                groupName: r["group_name"] ?? "",
                tags: r["tags"] ?? "",
                note: r["note"] ?? "",
                status: r["status"] ?? "未测试",
                lastCheck: r["last_check"] ?? "",
                createdAt: r["created_at"] ?? ""
            )
        }
        serverCommands = DB.shared.query("SELECT * FROM server_commands WHERE server_id IN (SELECT id FROM servers WHERE org_id=\(currentOrgId)) ORDER BY id DESC LIMIT 300").map { r in
            ServerCommand(
                id: Int64(r["id"] ?? "0") ?? 0,
                serverId: Int64(r["server_id"] ?? "0") ?? 0,
                serverName: r["server_name"] ?? "",
                command: r["command"] ?? "",
                output: r["output"] ?? "",
                exitCode: Int(r["exit_code"] ?? "0") ?? 0,
                duration: Double(r["duration"] ?? "0") ?? 0,
                source: r["source"] ?? "manual",
                createdAt: r["created_at"] ?? ""
            )
        }
    }

    func saveServer(_ s: ServerItem) {
        let now = DateUtil.now()
        // 登录密码 / 私钥只加密后落库
        let pass = SecretVault.seal(s.password), priKey = SecretVault.seal(s.privateKey)
        if s.id == 0 {
            DB.shared.run("""
                INSERT INTO servers(name,host,port,user,password,private_key,identity,group_name,tags,note,status,last_check,created_at,org_id)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """,
                [s.name, s.host, s.port, s.user, pass, priKey, s.identity, s.groupName, s.tags, s.note,
                 s.status, s.lastCheck, now, currentOrgId])
        } else {
            DB.shared.run("""
                UPDATE servers SET name=?,host=?,port=?,user=?,password=?,private_key=?,identity=?,group_name=?,tags=?,note=? WHERE id=?
                """,
                [s.name, s.host, s.port, s.user, pass, priKey, s.identity, s.groupName, s.tags, s.note, s.id])
        }
        reloadServers()
    }

    func deleteServer(_ id: Int64) {
        DB.shared.run("DELETE FROM servers WHERE id=?", [id])
        DB.shared.run("DELETE FROM server_commands WHERE server_id=?", [id])
        reloadServers()
    }

    func updateServerStatus(_ id: Int64, _ status: String) {
        DB.shared.run("UPDATE servers SET status=?, last_check=? WHERE id=?", [status, DateUtil.now(), id])
        reloadServers()
    }

    @discardableResult
    func addServerCommand(_ c: ServerCommand) -> Int64 {
        let id = DB.shared.run("""
            INSERT INTO server_commands(server_id,server_name,command,output,exit_code,duration,source,created_at)
            VALUES(?,?,?,?,?,?,?,?)
            """,
            [c.serverId, c.serverName, c.command, c.output, c.exitCode, c.duration, c.source, DateUtil.now()])
        serverCommands = DB.shared.query("SELECT * FROM server_commands WHERE server_id IN (SELECT id FROM servers WHERE org_id=\(currentOrgId)) ORDER BY id DESC LIMIT 300").map { r in
            ServerCommand(
                id: Int64(r["id"] ?? "0") ?? 0,
                serverId: Int64(r["server_id"] ?? "0") ?? 0,
                serverName: r["server_name"] ?? "",
                command: r["command"] ?? "",
                output: r["output"] ?? "",
                exitCode: Int(r["exit_code"] ?? "0") ?? 0,
                duration: Double(r["duration"] ?? "0") ?? 0,
                source: r["source"] ?? "manual",
                createdAt: r["created_at"] ?? ""
            )
        }
        return id
    }

    func commands(for serverId: Int64, limit: Int = 50) -> [ServerCommand] {
        serverCommands.filter { $0.serverId == serverId }.prefix(limit).map { $0 }
    }

    func clearServerCommands(_ serverId: Int64) {
        DB.shared.run("DELETE FROM server_commands WHERE server_id=?", [serverId])
        reloadServers()
    }

    /// 服务器配置摘要，用于列表与终端信息条
    static func endpoint(_ s: ServerItem) -> String {
        s.port == 22 ? s.host : "\(s.host):\(s.port)"
    }

    static func loginLabel(_ s: ServerItem) -> String {
        if !s.password.isEmpty { return "SSH 密码 · \(s.user)" }
        if !s.privateKey.isEmpty { return "SSH 私钥 · \(s.user)" }
        if !s.identity.isEmpty { return "SSH 密钥文件 · \(s.user)" }
        return "SSH · \(s.user)"
    }
}
