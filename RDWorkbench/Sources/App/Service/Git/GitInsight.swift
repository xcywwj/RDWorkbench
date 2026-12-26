import Foundation

// MARK: - Git 洞察
//
// 把仓库提交和工作台业务串起来：
//   · 项目关联了哪些仓库（projects.repo_ids）→ 取这些仓库近 N 天的提交
//   · 提交 ↔ 任务自动挂接：#任务编号 优先，其次按任务标题关键词匹配
//   · 汇总出「今日研发动态」材料，供日报生成 / 管家问答 / 总结复用

enum GitInsight {

    struct RepoGroup {
        let repo: RepoItem
        var commits: [GitCommit]
        var error: String = ""
    }

    struct TaskMatch {
        let task: TaskItem
        var commits: [GitCommit]
    }

    struct Digest {
        var groups: [RepoGroup] = []
        var matches: [TaskMatch] = []
        var statusChanged: [TaskItem] = []
        var overdue: [TaskItem] = []
        var dueSoon: [TaskItem] = []
        var generatedAt: String = DateUtil.now()

        /// 有没有任何内容（决定日报按钮给不给生成）
        var isEmpty: Bool {
            groups.allSatisfy { $0.commits.isEmpty } && statusChanged.isEmpty
        }

        /// 喂给 AI 的材料文本
        var material: String {
            var lines: [String] = ["【关联仓库提交（近 3 天）】"]
            for g in groups {
                if !g.error.isEmpty {
                    lines.append("仓库 \(g.repo.name)：拉取失败（\(g.error)）")
                    continue
                }
                if g.commits.isEmpty {
                    lines.append("仓库 \(g.repo.name)：近 3 天无提交")
                    continue
                }
                lines.append("仓库 \(g.repo.name)（\(g.repo.owner)/\(g.repo.repoName)，共 \(g.commits.count) 条）：")
                for c in g.commits.prefix(30) {
                    lines.append("- [\(shortDate(c.date))] \(c.author)：\(c.headline)")
                }
            }
            if !matches.isEmpty {
                lines.append("")
                lines.append("【提交 ↔ 任务挂接（自动匹配）】")
                for m in matches where !m.commits.isEmpty {
                    lines.append("任务「\(m.task.title)」（\(m.task.status)，负责人 \(m.task.assignee.isEmpty ? "未指派" : m.task.assignee)）命中 \(m.commits.count) 条提交：")
                    for c in m.commits.prefix(5) {
                        lines.append("- [\(shortDate(c.date))] \(c.author)：\(c.headline)")
                    }
                }
            }
            if !statusChanged.isEmpty {
                lines.append("")
                lines.append("【今日任务状态变化】")
                for t in statusChanged {
                    lines.append("- 「\(t.title)」→ \(t.status)（\(t.assignee.isEmpty ? "未指派" : t.assignee)）")
                }
            }
            if !overdue.isEmpty {
                lines.append("")
                lines.append("【已逾期任务】")
                for t in overdue { lines.append("- 「\(t.title)」原定 \(t.dueDate)（\(t.status)）") }
            }
            if !dueSoon.isEmpty {
                lines.append("")
                lines.append("【7 天内到期】")
                for t in dueSoon { lines.append("- 「\(t.title)」\(t.dueDate)（\(t.status)）") }
            }
            return lines.joined(separator: "\n")
        }

        private func shortDate(_ s: String) -> String {
            s.count >= 10 ? String(s.prefix(10)) : s
        }
    }

    // MARK: 取提交

    /// 取仓库近 N 天的提交。online = true 时先在线拉默认分支（拉失败回退缓存），false 只读缓存。
    static func fetchCommits(repo: RepoItem, store: Store, days: Int = 3, online: Bool = true) async -> RepoGroup {
        var group = RepoGroup(repo: repo, commits: [])
        // 本地仓库直接读本机 git，不联网、也不依赖远端缓存
        if repo.isLocal {
            let root = repo.localPath
            let all = await Task.detached { LocalGitService.log(root: root, limit: 200) }.value
            group.commits = filterByDays(all, days: days)
            if all.isEmpty, !FileManager.default.fileExists(atPath: root) {
                group.error = "仓库目录不存在：\(root)"
            }
            return group
        }
        if online {
            do {
                let branch = try await defaultBranch(repo: repo, store: store)
                let commits = try await GitService.commits(repo, branch: branch, limit: 60)
                if !commits.isEmpty {
                    store.cacheSet(repoId: repo.id, kind: "commits:" + branch, payload: jsonCommits(commits))
                }
                group.commits = filterByDays(commits, days: days)
            } catch {
                group.error = error.localizedDescription
                // 在线失败回退缓存里的最新分支数据
                group.commits = cachedCommits(repo: repo, store: store, days: days)
                if !group.commits.isEmpty { group.error = "" }
            }
        } else {
            group.commits = cachedCommits(repo: repo, store: store, days: days)
        }
        return group
    }

    private static func defaultBranch(repo: RepoItem, store: Store) async throws -> String {
        if !repo.defaultBranch.isEmpty { return repo.defaultBranch }
        if let m = store.cacheGet(repoId: repo.id, kind: "meta"),
           let data = m.data(using: .utf8),
           let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let b = d["default_branch"] as? String, !b.isEmpty {
            return b
        }
        let bs = try await GitService.branches(repo)
        return bs.first?.name ?? "master"
    }

    /// 遍历该仓库缓存的全部分支提交，合并去重后按时间过滤
    private static func cachedCommits(repo: RepoItem, store: Store, days: Int) -> [GitCommit] {
        var all: [GitCommit] = []
        for kind in store.cacheKinds(repoId: repo.id) where kind.hasPrefix("commits:") {
            if let s = store.cacheGet(repoId: repo.id, kind: kind) {
                all += decodeCommits(s)
            }
        }
        let unique = Dictionary(grouping: all, by: { $0.sha }).compactMap { $0.value.first }
        return filterByDays(unique.sorted { $0.date > $1.date }, days: days)
    }

    private static let isoFull: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso: ISO8601DateFormatter = ISO8601DateFormatter()

    private static func filterByDays(_ commits: [GitCommit], days: Int) -> [GitCommit] {
        let cal = Calendar.current
        let limit = cal.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        return commits.filter { c in
            // Gitea 返回 RFC3339（可能带毫秒）；解析失败时保守保留（宁多勿漏）
            guard let d = isoFull.date(from: c.date) ?? iso.date(from: c.date) ?? DateUtil.parse(c.date) else { return true }
            return d >= limit
        }
    }

    private static func decodeCommits(_ s: String) -> [GitCommit] {
        guard let data = s.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return arr.compactMap { c in
            guard let sha = c["sha"] as? String else { return nil }
            return GitCommit(sha: sha, message: c["message"] as? String ?? "",
                             author: c["author"] as? String ?? "-",
                             date: c["date"] as? String ?? "",
                             htmlUrl: c["html_url"] as? String ?? "")
        }
    }

    private static func jsonCommits(_ cs: [GitCommit]) -> String {
        let arr: [[String: Any]] = cs.map {
            ["sha": $0.sha, "message": $0.message, "author": $0.author, "date": $0.date, "html_url": $0.htmlUrl]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: arr) else { return "[]" }
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    // MARK: 提交 ↔ 任务匹配

    /// 匹配规则：message 里的 #任务编号 优先（一票命中）；否则标题关键词（≥2 字词元）包含匹配。
    private static let stopWords: Set<String> = [
        "修复", "完成", "支持", "优化", "添加", "更新", "处理", "修改", "调整", "删除", "新增",
        "实现", "整理", "检查", "测试", "回归", "上线", "发布", "合入", "重构", "排查", "解决",
        "以及", "相关", "问题", "内容", "部分", "工作", "进行", "需要",
    ]

    static func matchCommits(_ commits: [GitCommit], to tasks: [TaskItem]) -> [TaskMatch] {
        guard !commits.isEmpty, !tasks.isEmpty else { return tasks.map { TaskMatch(task: $0, commits: []) } }
        var result = tasks.map { TaskMatch(task: $0, commits: []) }
        let byNumber = Dictionary(uniqueKeysWithValues: result.map { (Int($0.task.id), $0.task) })

        for c in commits {
            let headline = c.headline
            // 1) #编号 精确挂接
            if let range = headline.range(of: #"#(\d+)"#, options: .regularExpression) {
                let numText = headline[range].dropFirst()
                if let tid = Int(numText), let task = byNumber[tid] {
                    if let idx = result.firstIndex(where: { $0.task.id == task.id }) {
                        result[idx].commits.append(c)
                    }
                    continue
                }
            }
            // 2) 关键词匹配：任务标题拆词，词元出现在提交标题里即命中
            for idx in result.indices {
                if result[idx].commits.contains(where: { $0.sha == c.sha }) { continue }
                if matches(headline, title: result[idx].task.title) {
                    result[idx].commits.append(c)
                }
            }
        }
        return result
    }

    private static func matches(_ headline: String, title: String) -> Bool {
        if headline.contains(title) && title.count >= 4 { return true }
        for token in tokenize(title) where token.count >= 2 && !stopWords.contains(token) {
            if headline.contains(token) { return true }
        }
        return false
    }

    /// 标题拆词：按空白与标点切段，中文长段再按常见动词边界粗切
    static func tokenize(_ title: String) -> [String] {
        let seps = CharacterSet.whitespaces.union(CharacterSet.punctuationCharacters)
        let raw = title.components(separatedBy: seps).filter { !$0.isEmpty }
        var tokens: [String] = []
        for seg in raw {
            if seg.count <= 4 {
                tokens.append(seg)
            } else {
                // 长段取滑动 2-gram 太碎；改为取前 4 字 + 全段，兼顾「订单查询」这类短语
                tokens.append(String(seg.prefix(4)))
                tokens.append(seg)
            }
        }
        return Array(Set(tokens))
    }

    // MARK: 今日汇总

    /// 汇总全部关联了仓库的项目的研发动态。online = true 时在线刷新提交。
    static func dailyDigest(store: Store, online: Bool = true) async -> Digest {
        var d = Digest()
        let linked = store.projects.filter { !$0.repoIdList.isEmpty }
        var commits: [GitCommit] = []
        for p in linked {
            for rid in p.repoIdList {
                guard let repo = store.repos.first(where: { $0.id == rid }) else { continue }
                // 同一仓库被多个项目关联时只拉一次
                if d.groups.contains(where: { $0.repo.id == repo.id }) { continue }
                let g = await fetchCommits(repo: repo, store: store, days: 3, online: online)
                commits += g.commits
                d.groups.append(g)
            }
        }

        let openTasks = store.tasks.filter { TaskStatus.open.contains($0.status) }
        d.matches = matchCommits(commits, to: openTasks)
        d.statusChanged = store.tasks
            .filter { $0.updatedAt.hasPrefix(DateUtil.today()) && $0.createdAt != $0.updatedAt }
            .sorted { $0.updatedAt > $1.updatedAt }
        d.overdue = openTasks.filter {
            guard !$0.dueDate.isEmpty, let dd = DateUtil.dayFmt.date(from: $0.dueDate) else { return false }
            return dd < DateUtil.dayFmt.date(from: DateUtil.today()) ?? Date()
        }
        d.dueSoon = store.tasks.filter { t in
            guard t.status != "已完成", !t.dueDate.isEmpty,
                  let dd = DateUtil.dayFmt.date(from: t.dueDate) else { return false }
            let days = Calendar.current.dateComponents([.day], from: Date(), to: dd).day ?? 99
            return days >= 0 && days <= 7
        }.sorted { $0.dueDate < $1.dueDate }
        return d
    }
}
