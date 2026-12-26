// 运维中心模型：服务器配置 ServerItem 与命令执行记录 ServerCommand。
//
// 密码 / 私钥在库里是加密串（由 Store+Server 负责 seal/open），模型里仍是明文；
// status 只是「最近一次用户主动连接或测试」的结果，本机没有常驻探针，别当实时监控数据用。
//
import Foundation

struct ServerItem: Identifiable, Hashable {
    var id: Int64 = 0
    var name: String = ""
    var host: String = ""
    var port: Int = 22
    var user: String = "root"
    /// 登录密码（短字符，存本地 SQLite；留空走私钥 / ssh-agent）
    var password: String = ""
    /// 私钥内容（整段粘贴，如 -----BEGIN OPENSSH PRIVATE KEY-----；与密码二选一）
    var privateKey: String = ""
    /// 私钥路径（旧字段，留空则用系统默认 ~/.ssh/id_* 或 ssh-agent）
    var identity: String = ""
    var groupName: String = ""
    var tags: String = ""
    var note: String = ""
    /// 最近一次「用户主动连接 / 手动测试」的结果：可连接 / 连接失败 / 未测试
    /// 注意：本机主动连服务器，没有常驻探针，状态只会在你测试或打开终端后更新
    var status: String = "未测试"
    var lastCheck: String = ""
    var createdAt: String = ""
}

struct ServerCommand: Identifiable, Hashable {
    var id: Int64 = 0
    var serverId: Int64 = 0
    var serverName: String = ""
    var command: String = ""
    var output: String = ""
    var exitCode: Int = 0
    var duration: Double = 0
    /// manual（手输）/ agent（Agent 触发）
    var source: String = "manual"
    var createdAt: String = ""
}
