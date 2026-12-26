import SwiftUI

// Git 审阅页的视图模型：负责「本机缓存优先」的仓库数据读取、手动同步与分支切换。
// 数据来源：Store.cacheGet / cacheSet（本地缓存表）+ GitService（只有点「更新」时才联网）。
// 维护注意：打开页面一律先读缓存，只有手动 sync 或切到没缓存的分支才请求接口；
//          缓存 payload 是 JSON 字符串，字段名沿用 Gitea 接口（库里存的就是原始响应结构）。

@MainActor
final class GitVM: ObservableObject {
    @Published var branches: [GitBranch] = []
    @Published var commits: [GitCommit] = []
    @Published var pulls: [GitPull] = []
    @Published var meta: GitRepoMeta?
    @Published var selectedBranch: String = ""
    @Published var busy = false
    @Published var message = ""

    // MARK: 缓存读写

    func loadCached(_ repo: RepoItem, store: Store) {
        branches = decode(store.cacheGet(repoId: repo.id, kind: "branches") ?? "").0
        pulls = decodePulls(store.cacheGet(repoId: repo.id, kind: "pulls") ?? "")
        if let m = store.cacheGet(repoId: repo.id, kind: "meta"), let data = m.data(using: .utf8),
           let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            meta = GitRepoMeta(fullName: d["full_name"] as? String ?? "", description: d["description"] as? String ?? "",
                               defaultBranch: d["default_branch"] as? String ?? "", openPRs: d["open_pr_counter"] as? Int ?? 0,
                               openIssues: d["open_issues_count"] as? Int ?? 0, stars: d["stars_count"] as? Int ?? 0,
                               sizeKB: d["size"] as? Int ?? 0, language: d["language"] as? String ?? "-",
                               htmlUrl: d["html_url"] as? String ?? "")
        }
        if selectedBranch.isEmpty { selectedBranch = meta?.defaultBranch ?? branches.first?.name ?? "" }
        if selectedBranch.isEmpty {
            commits = []
        } else {
            commits = decodeCommits(store.cacheGet(repoId: repo.id, kind: "commits:" + selectedBranch) ?? "")
        }
        message = storedMessage(repo, store: store)
    }

    private func storedMessage(_ repo: RepoItem, store: Store) -> String {
        if !repo.lastError.isEmpty { return "上次同步失败：\(repo.lastError)" }
        if repo.lastSync.isEmpty { return "尚未同步，点击「更新」拉取数据" }
        if let age = store.cacheAge(repoId: repo.id, kind: "meta") { return "缓存于 \(DateUtil.relative(age))（同步时间 \(repo.lastSync)）" }
        return "最后同步 \(repo.lastSync)"
    }

    // MARK: 手动同步

    func sync(_ repo: RepoItem, store: Store, branchLimit: Int = 10, commitLimit: Int = 40) async {
        busy = true
        message = "正在拉取…"
        do {
            let metaJSON = try await GitService.metaJSON(repo)
            store.cacheSet(repoId: repo.id, kind: "meta", payload: jsonString(metaJSON))

            let bs = try await GitService.branches(repo)
            store.cacheSet(repoId: repo.id, kind: "branches", payload: jsonString(branchesToJSON(bs)))

            let ps = try await GitService.pulls(repo)
            store.cacheSet(repoId: repo.id, kind: "pulls", payload: jsonString(pullsToJSON(ps)))

            let target = selectedBranch.isEmpty ? (meta?.defaultBranch ?? bs.first?.name ?? "master") : selectedBranch
            for b in bs.prefix(branchLimit) {
                let cs = try await GitService.commits(repo, branch: b.name, limit: commitLimit)
                store.cacheSet(repoId: repo.id, kind: "commits:" + b.name, payload: jsonString(commitsToJSON(cs)))
            }
            selectedBranch = target
            store.touchRepo(repo.id, error: nil)
            loadCached(repo, store: store)
            message = "已更新 \(bs.count) 个分支的提交记录"
        } catch {
            store.touchRepo(repo.id, error: error.localizedDescription)
            message = "同步失败：\(error.localizedDescription)"
        }
        busy = false
    }

    /// 切换分支优先读缓存，无缓存时按需拉该分支
    func selectBranch(_ repo: RepoItem, branch: String, store: Store) async {
        selectedBranch = branch
        if let cached = store.cacheGet(repoId: repo.id, kind: "commits:" + branch) {
            commits = decodeCommits(cached)
            message = "\(branch) 分支 · 缓存数据（\(DateUtil.relative(store.cacheAge(repoId: repo.id, kind: "commits:" + branch) ?? ""))更新）"
        } else {
            busy = true
            message = "正在拉取 \(branch) 分支…"
            do {
                let cs = try await GitService.commits(repo, branch: branch, limit: 40)
                store.cacheSet(repoId: repo.id, kind: "commits:" + branch, payload: jsonString(commitsToJSON(cs)))
                commits = cs
                message = "\(branch) 分支已拉取 \(cs.count) 条提交"
            } catch {
                commits = []
                message = "拉取失败：\(error.localizedDescription)"
            }
            busy = false
        }
    }

    // MARK: JSON 编解码

    private func jsonString(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return "[]" }
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private func branchesToJSON(_ bs: [GitBranch]) -> Any {
        bs.map { ["name": $0.name, "sha": $0.sha] }
    }

    private func commitsToJSON(_ cs: [GitCommit]) -> Any {
        cs.map { ["sha": $0.sha, "message": $0.message, "author": $0.author, "date": $0.date, "html_url": $0.htmlUrl] }
    }

    private func pullsToJSON(_ ps: [GitPull]) -> Any {
        ps.map { ["number": $0.number, "title": $0.title, "author": $0.author, "date": $0.date, "html_url": $0.htmlUrl] } as [[String: Any]]
    }

    private func decode(_ s: String) -> ([GitBranch], String) {
        guard let data = s.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return ([], s) }
        let bs = arr.compactMap { GitBranch(name: $0["name"] as? String ?? "", sha: $0["sha"] as? String ?? "") }
        return (bs, s)
    }

    private func decodeCommits(_ s: String) -> [GitCommit] {
        guard let data = s.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return arr.compactMap { c in
            guard let sha = c["sha"] as? String else { return nil }
            return GitCommit(sha: sha, message: c["message"] as? String ?? "", author: c["author"] as? String ?? "-",
                             date: c["date"] as? String ?? "", htmlUrl: c["html_url"] as? String ?? "")
        }
    }

    private func decodePulls(_ s: String) -> [GitPull] {
        guard let data = s.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return arr.compactMap { p in
            guard let n = p["number"] as? Int else { return nil }
            return GitPull(number: n, title: p["title"] as? String ?? "", author: p["author"] as? String ?? "-",
                           date: p["date"] as? String ?? "", htmlUrl: p["html_url"] as? String ?? "")
        }
    }
}
