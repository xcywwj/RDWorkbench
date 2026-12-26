import Foundation

// MARK: - Git 仓库接口（Gitea REST）
//
// 只读访问：列分支、拉提交、取 diff、看 PR、按账号导入仓库。
// 走的是 Gitea 的 /api/v1 REST，顺带兼容 GitHub / GitLab 风格的字段名，
// 所以同一套解析能对付内网 Gitea 和公网 GitHub。
//
// 几个约定：
//   · 认证：优先 token（Authorization: token xxx），没有就退回 Basic 用户名+密码；
//     两种凭据在库里都是密文，取出来之前已经过 SecretVault 解密。
//   · 远端地址末尾的斜杠统一去掉（base(of:)），避免拼出 //api/v1 这种 404 路径。
//   · 这里只负责「一次请求拿一段数据」，缓存在 GitVM 里（界面读缓存，点更新才联网）。
//
// 数据结构放在 Model/GitModels.swift，本文件只留 GitService 的请求与解析。


enum GitService {
    static func authHeader(for repo: RepoItem) -> [String: String] {
        if repo.authType == "token" && !repo.token.isEmpty {
            return ["Authorization": "token \(repo.token)"]
        }
        let raw = "\(repo.username):\(repo.password)"
        let b64 = Data(raw.utf8).base64EncodedString()
        return ["Authorization": "Basic \(b64)"]
    }

    static func base(of repo: RepoItem) -> String {
        var s = repo.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// 路径段编码：owner / 仓库名 / 分支名 / sha 都可能带空格、中文或 `&`。
    /// 不编码的话 URL(string:) 可能返回 nil（强解包即崩溃），`&` 还会把查询参数截断成错查。
    private static func esc(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? segment
    }

    /// 安全拼 URL：配置里地址写错（多空格、缺协议）时抛 badHost 由界面提示，而不是崩掉整窗。
    private static func makeURL(_ repo: RepoItem, path: String) throws -> URL {
        guard let url = URL(string: "\(base(of: repo))\(path)") else { throw GitError.badHost }
        return url
    }

    static func request(_ repo: RepoItem, path: String) throws -> URLRequest {
        var r = URLRequest(url: try makeURL(repo, path: path), timeoutInterval: 20)
        for (k, v) in authHeader(for: repo) { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        return r
    }

    static func fetchJSON(_ repo: RepoItem, path: String) async throws -> Any {
        let (data, resp) = try await URLSession.shared.data(for: try request(repo, path: path))
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw GitError.http(http.statusCode, String(msg.prefix(80)))
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    /// 原始 meta JSON：界面要缓存完整响应，不只是解析后的字段
    static func metaJSON(_ repo: RepoItem) async throws -> Any {
        try await fetchJSON(repo, path: "/api/v1/repos/\(esc(repo.owner))/\(esc(repo.repoName))")
    }

    static func meta(_ repo: RepoItem) async throws -> GitRepoMeta {
        let json = try await fetchJSON(repo, path: "/api/v1/repos/\(esc(repo.owner))/\(esc(repo.repoName))")
        guard let d = json as? [String: Any] else { throw GitError.badHost }
        return GitRepoMeta(
            fullName: d["full_name"] as? String ?? "\(repo.owner)/\(repo.repoName)",
            description: d["description"] as? String ?? "",
            defaultBranch: d["default_branch"] as? String ?? "master",
            openPRs: d["open_pr_counter"] as? Int ?? 0,
            openIssues: d["open_issues_count"] as? Int ?? 0,
            stars: d["stars_count"] as? Int ?? 0,
            sizeKB: d["size"] as? Int ?? 0,
            language: d["language"] as? String ?? "-",
            htmlUrl: d["html_url"] as? String ?? base(of: repo)
        )
    }

    static func branches(_ repo: RepoItem) async throws -> [GitBranch] {
        let json = try await fetchJSON(repo, path: "/api/v1/repos/\(esc(repo.owner))/\(esc(repo.repoName))/branches")
        guard let arr = json as? [[String: Any]] else { return [] }
        return arr.compactMap { b in
            guard let name = b["name"] as? String else { return nil }
            let sha = (b["commit"] as? [String: Any])?["id"] as? String ?? ""
            return GitBranch(name: name, sha: sha)
        }
    }

    static func commits(_ repo: RepoItem, branch: String, limit: Int = 50) async throws -> [GitCommit] {
        let json = try await fetchJSON(repo, path: "/api/v1/repos/\(esc(repo.owner))/\(esc(repo.repoName))/commits?sha=\(esc(branch))&limit=\(limit)")
        guard let arr = json as? [[String: Any]] else { return [] }
        return arr.compactMap { c in
            guard let sha = c["sha"] as? String else { return nil }
            let commit = c["commit"] as? [String: Any] ?? [:]
            let authorDict = commit["author"] as? [String: Any] ?? [:]
            let author = (c["author"] as? [String: Any])?["full_name"] as? String
                ?? authorDict["name"] as? String ?? "-"
            let date = authorDict["date"] as? String ?? ""
            let msg = commit["message"] as? String ?? ""
            return GitCommit(sha: sha, message: msg, author: author, date: date,
                             htmlUrl: (c["html_url"] as? String) ?? "")
        }
    }

    static func pulls(_ repo: RepoItem) async throws -> [GitPull] {
        let json = try await fetchJSON(repo, path: "/api/v1/repos/\(esc(repo.owner))/\(esc(repo.repoName))/pulls?state=open")
        guard let arr = json as? [[String: Any]] else { return [] }
        return arr.compactMap { p in
            guard let n = p["number"] as? Int else { return nil }
            let author = (p["user"] as? [String: Any])?["full_name"] as? String
                ?? (p["user"] as? [String: Any])?["login"] as? String ?? "-"
            return GitPull(number: n, title: p["title"] as? String ?? "", author: author,
                           date: p["created_at"] as? String ?? "", htmlUrl: p["html_url"] as? String ?? "")
        }
    }

    /// 该账号下可见的全部仓库（用于快速添加）
    static func listUserRepos(repo: RepoItem) async throws -> [[String: Any]] {
        let json = try await fetchJSON(repo, path: "/api/v1/user/repos?per_page=100")
        return json as? [[String: Any]] ?? []
    }

    static func diff(_ repo: RepoItem, sha: String) async throws -> String {
        let url = try makeURL(repo, path: "/api/v1/repos/\(esc(repo.owner))/\(esc(repo.repoName))/git/commits/\(esc(sha)).diff")
        var r = URLRequest(url: url, timeoutInterval: 25)
        for (k, v) in authHeader(for: repo) { r.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await URLSession.shared.data(for: r)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw GitError.http(http.statusCode, "获取 diff 失败")
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// 从 unified diff 里解析出每个文件的增删行数
    static func parseDiff(_ diff: String) -> [GitFileStat] {
        var result: [GitFileStat] = []
        var current: String?
        var added = 0
        var removed = 0
        func flush() {
            if let f = current { result.append(GitFileStat(file: f, added: added, removed: removed)) }
            current = nil; added = 0; removed = 0
        }
        for rawLine in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.hasPrefix("diff --git ") {
                flush()
                if let range = line.range(of: "b/") {
                    current = String(line[range.upperBound...])
                } else { current = "unknown" }
            } else if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("index ") || line.hasPrefix("new file") || line.hasPrefix("deleted file") || line.hasPrefix("similarity") || line.hasPrefix("rename ") || line.hasPrefix("Binary files") {
                continue
            } else if line.hasPrefix("+") {
                added += 1
            } else if line.hasPrefix("-") {
                removed += 1
            }
        }
        flush()
        return result
    }
}
