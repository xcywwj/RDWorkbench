// Git 仓库配置模型：一个 RepoItem 对应 repos 表一行。
//
// token/password 在库里是加密串：Store 读出来时用 SecretVault.open 解、写时 seal，
// 模型这里存明文，只有进出数据库的那一刻过加密层，别在别处再手动加解密。
//
import Foundation

struct RepoItem: Identifiable, Hashable {
    var id: Int64 = 0
    var name: String = ""
    /// 本机仓库目录（绝对路径）。非空即「本地仓库」，走 LocalGitService，不再访问远端接口。
    var localPath: String = ""
    var baseUrl: String = ""
    var owner: String = ""
    var repoName: String = ""
    var authType: String = "token"
    var token: String = ""
    var username: String = ""
    var password: String = ""
    var defaultBranch: String = ""
    var enabled: Int = 1
    var lastSync: String = ""
    var lastError: String = ""
    var createdAt: String = ""

    /// 本地仓库（已绑定本机文件夹）
    var isLocal: Bool { !localPath.isEmpty }

    /// 左侧列表的副标题：本地显示路径，远端显示 owner/repo
    var subtitle: String {
        if isLocal { return localPath }
        if owner.isEmpty && repoName.isEmpty { return baseUrl }
        return "\(owner)/\(repoName)"
    }
}

// MARK: - Git 数据结构
//
// 只读数据：提交 / 分支 / PR / 仓库元信息 / diff 文件统计 / 请求错误。
// 由 GiteaService 解析 REST 响应产出，GitVM 缓存后供页面展示；不含任何请求逻辑。

struct GitCommit: Identifiable, Hashable {
    let sha: String
    let message: String
    let author: String
    let date: String
    let htmlUrl: String
    var id: String { sha }
    var shortSha: String { String(sha.prefix(8)) }
    var headline: String {
        message.components(separatedBy: "\n").first ?? message
    }
}

struct GitBranch: Identifiable, Hashable {
    let name: String
    let sha: String
    var id: String { name }
}

struct GitPull: Identifiable, Hashable {
    let number: Int
    let title: String
    let author: String
    let date: String
    let htmlUrl: String
    var id: Int { number }
}

struct GitRepoMeta {
    let fullName: String
    let description: String
    let defaultBranch: String
    let openPRs: Int
    let openIssues: Int
    let stars: Int
    let sizeKB: Int
    let language: String
    let htmlUrl: String
}

struct GitFileStat: Hashable {
    let file: String
    let added: Int
    let removed: Int
}

enum GitError: LocalizedError {
    case badHost
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .badHost: return "仓库地址无法解析"
        case .http(let code, let msg): return "HTTP \(code)：\(msg)"
        }
    }
}
