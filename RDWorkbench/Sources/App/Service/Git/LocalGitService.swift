import Foundation

// MARK: - 本机 Git 仓库操作（直接调用 /usr/bin/git）
//
// 与 GiteaService 的分工：GiteaService 走远端 REST（只读），这里操作本机工作区
// （探测、状态、diff、暂存、提交、分支、合并、拉取/推送），不需要任何令牌。
//
// 几个约定：
//   · 所有命令都带 `-C <root>`，root 必须是 `rev-parse --show-toplevel` 的结果；
//     用户选到仓库子目录时对外统一用仓库根目录，避免状态/diff 路径对不上。
//   · 统一设置 LC_ALL=C：git 的提示语保持英文，便于判断「Already up to date / CONFLICT」
//     这类状态；文件名是原始字节，不受 locale 影响。
//   · GIT_TERMINAL_PROMPT=0 + BatchMode ssh：网络操作宁可失败也不能卡在交互式密码输入。
//   · 子进程输出必须并发读取：只 waitUntilExit 再读管道，diff 超过管道缓冲区（64KB）就会死锁。
//   · 这里只做「一次命令拿一段数据」，界面状态与刷新节奏在 LocalGitVM 里。

/// 一次 git 命令的结果。exitCode 非 0 不代表一定异常（如 `diff --no-index` 用 1 表示「有差异」），
/// 由调用方按命令语义判断。
struct GitCommandResult {
    let exitCode: Int32
    let output: String
    let error: String

    var ok: Bool { exitCode == 0 }
    /// stderr 优先：git 的错误说明几乎都在 stderr，stdout 往往是空
    var combined: String {
        let e = error.trimmingCharacters(in: .whitespacesAndNewlines)
        if !e.isEmpty { return e }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum LocalGitError: LocalizedError {
    case pathMissing(String)
    case notDirectory(String)
    case emptyFolder
    case notRepository
    case bareRepository
    case gitUnavailable
    case timeout
    case command(String)

    var errorDescription: String? {
        switch self {
        case .pathMissing(let p): return "文件夹不存在：\(p)"
        case .notDirectory(let p): return "这不是一个文件夹：\(p)"
        case .emptyFolder: return "文件夹是空的，无法添加为 Git 仓库"
        case .notRepository: return "该文件夹没有连接 Git（找不到 .git 仓库），无法添加"
        case .bareRepository: return "这是裸仓库（bare），没有工作区文件，无法在 Git 审阅里使用"
        case .gitUnavailable: return "本机找不到 git（/usr/bin/git），无法执行仓库操作"
        case .timeout: return "Git 命令超时，已中止"
        case .command(let m): return m
        }
    }
}

// MARK: - 探测结果（保存仓库前校验）

struct LocalRepoProbe {
    let root: String        // 仓库根目录（绝对路径）
    let name: String        // 目录名
    let branch: String      // 当前分支（游离头时为 HEAD）
    let headSha: String     // 还没有提交时为空
    let commitCount: Int
    let isClean: Bool
    let changedCount: Int
}

// MARK: - 工作区状态

struct LocalGitStatusEntry: Identifiable, Hashable {
    /// 相对仓库根目录的路径（重命名时是新路径）
    let path: String
    /// 重命名 / 复制的旧路径，其余为空
    let originalPath: String
    /// porcelain 的 X（暂存区）与 Y（工作区）
    let index: Character
    let workTree: Character

    var id: String { path }

    var isRenamed: Bool { index == "R" || workTree == "R" || index == "C" || workTree == "C" }
    var isUntracked: Bool { index == "?" }
    var isConflicted: Bool {
        ["DD", "AU", "UD", "UA", "DU", "AA", "UU"].contains("\(index)\(workTree)")
    }
    /// 暂存区里有内容（X 不是空格/问号）
    var isStaged: Bool { index != " " && index != "?" }
    /// 工作区还有未暂存改动
    var hasWorktreeChange: Bool { workTree != " " }

    /// 列表里展示的名字：重命名显示 `旧 → 新`
    var displayName: String {
        if isRenamed, !originalPath.isEmpty { return "\(originalPath) → \(path)" }
        return path
    }

    var kindLabel: String {
        if isConflicted { return "冲突" }
        if isUntracked { return "新增" }
        for c in [index, workTree] {
            switch c {
            case "A": return "新增"
            case "M": return "修改"
            case "D": return "删除"
            case "R": return "重命名"
            case "C": return "复制"
            case "T": return "类型变更"
            default: continue
            }
        }
        return "改动"
    }

    /// 提交勾选时要一起传给 git 的路径（重命名要带旧路径，删除才能正确入索引）
    var pathspec: [String] {
        if isRenamed, !originalPath.isEmpty { return [path, originalPath] }
        return [path]
    }
}

struct LocalGitStatus {
    let branch: String
    let detached: Bool
    let upstream: String
    let ahead: Int
    let behind: Int
    let headSha: String
    let entries: [LocalGitStatusEntry]
    let merging: Bool
    let rebasing: Bool

    var isClean: Bool { entries.isEmpty }
    var stagedCount: Int { entries.filter { $0.isStaged }.count }
    var conflicted: [LocalGitStatusEntry] { entries.filter { $0.isConflicted } }
    var changedCount: Int { entries.count }
}

struct LocalGitBranch: Identifiable, Hashable {
    let name: String
    let sha: String
    let upstream: String
    let isCurrent: Bool
    var id: String { name }
}

struct LocalGitMergeResult {
    let ok: Bool
    let summary: String
    let conflicts: [String]
    let alreadyUpToDate: Bool
    let fastForward: Bool
}

// MARK: - 服务

enum LocalGitService {

    static let gitPath = "/usr/bin/git"
    /// 单次 diff 最多带回的字符数：大仓库整库 diff 能到几十 MB，界面渲染不动
    static let diffCap = 200_000

    // MARK: 命令执行

    /// 同步执行一条 git 命令（内部用信号量做超时；调用方在后台队列里跑）。
    static func run(_ root: String, _ args: [String], timeout: TimeInterval = 30) -> GitCommandResult {
        guard FileManager.default.isExecutableFile(atPath: gitPath) else {
            return GitCommandResult(exitCode: -1, output: "", error: LocalGitError.gitUnavailable.localizedDescription)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gitPath)
        process.arguments = ["-C", root] + args
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        env["LANG"] = "C"
        env["GIT_PAGER"] = "cat"
        env["PAGER"] = "cat"
        env["GIT_TERMINAL_PROMPT"] = "0"
        // 需要口令的 ssh 仓库直接失败，别把界面卡在「等待输入密码」
        env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes -o ConnectTimeout=10"
        process.environment = env

        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        do {
            try process.run()
        } catch {
            group.wait()
            return GitCommandResult(exitCode: -1, output: "", error: error.localizedDescription)
        }

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 3)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            group.wait()
            return GitCommandResult(exitCode: -1, output: "", error: LocalGitError.timeout.localizedDescription)
        }
        group.wait()
        let out = String(decoding: outData, as: UTF8.self)
        let err = String(decoding: errData, as: UTF8.self)
        return GitCommandResult(exitCode: process.terminationStatus, output: out, error: err)
    }

    // MARK: 探测 / 校验

    /// 校验用户选的文件夹能不能作为仓库添加：
    /// 文件夹必须存在、非空、且已经在 Git 管理下（返回仓库根目录）。裸仓库拒绝。
    static func probe(path: String) throws -> LocalRepoProbe {
        let expanded = (path as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir) else {
            throw LocalGitError.pathMissing(expanded)
        }
        guard isDir.boolValue else { throw LocalGitError.notDirectory(expanded) }

        // 空目录判定：.git / .DS_Store 不算内容（刚 git init 的空仓库也按「空」处理，
        // 让用户先把代码放进去，避免添加一个没东西可看的仓库）
        let names = (try? FileManager.default.contentsOfDirectory(atPath: expanded)) ?? []
        let meaningful = names.filter { $0 != ".git" && $0 != ".DS_Store" }
        guard !meaningful.isEmpty else { throw LocalGitError.emptyFolder }

        let top = run(expanded, ["rev-parse", "--show-toplevel"])
        guard top.ok else { throw LocalGitError.notRepository }
        let root = top.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !root.isEmpty else { throw LocalGitError.notRepository }

        let bare = run(root, ["rev-parse", "--is-bare-repository"])
        if bare.output.trimmingCharacters(in: .whitespacesAndNewlines) == "true" {
            throw LocalGitError.bareRepository
        }

        let head = run(root, ["rev-parse", "--verify", "HEAD"])
        let sha = head.ok ? head.output.trimmingCharacters(in: .whitespacesAndNewlines) : ""

        var branch = ""
        let sym = run(root, ["symbolic-ref", "--short", "-q", "HEAD"])
        if sym.ok { branch = sym.output.trimmingCharacters(in: .whitespacesAndNewlines) }
        if branch.isEmpty { branch = sha.isEmpty ? "main" : "HEAD" }

        let countText = run(root, ["rev-list", "--count", "HEAD"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = Int(countText) ?? 0

        let entries = parsePorcelain(run(root, ["status", "--porcelain=v1", "-z", "--untracked-files=all"]).output)
        let name = (root as NSString).lastPathComponent
        return LocalRepoProbe(root: root, name: name, branch: branch, headSha: sha,
                              commitCount: count, isClean: entries.isEmpty, changedCount: entries.count)
    }

    // MARK: 状态

    static func status(root: String) throws -> LocalGitStatus {
        let s = run(root, ["status", "--porcelain=v1", "-z", "--untracked-files=all"])
        guard s.ok else { throw LocalGitError.command(s.combined) }
        let entries = parsePorcelain(s.output)

        let sym = run(root, ["symbolic-ref", "--short", "-q", "HEAD"])
        let detached = !sym.ok
        let branch = detached
            ? "HEAD"
            : sym.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = run(root, ["rev-parse", "--verify", "HEAD"])
        let sha = head.ok ? head.output.trimmingCharacters(in: .whitespacesAndNewlines) : ""

        var upstream = ""
        var ahead = 0, behind = 0
        let up = run(root, ["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"])
        if up.ok {
            upstream = up.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let counts = run(root, ["rev-list", "--left-right", "--count", "\(upstream)...HEAD"])
            if counts.ok {
                let parts = counts.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    .split(whereSeparator: { $0 == "\t" || $0 == " " })
                if parts.count == 2 {
                    behind = Int(parts[0]) ?? 0
                    ahead = Int(parts[1]) ?? 0
                }
            }
        }

        let merging = run(root, ["rev-parse", "-q", "--verify", "MERGE_HEAD"]).ok
        let rebasing = run(root, ["rev-parse", "-q", "--verify", "REBASE_HEAD"]).ok
        return LocalGitStatus(branch: branch, detached: detached, upstream: upstream,
                              ahead: ahead, behind: behind, headSha: sha,
                              entries: entries, merging: merging, rebasing: rebasing)
    }

    /// 纯函数：解析 `git status --porcelain=v1 -z` 的输出。重命名/复制条目后紧跟旧路径。
    static func parsePorcelain(_ raw: String) -> [LocalGitStatusEntry] {
        var tokens = raw.components(separatedBy: "\u{00}")
        if tokens.last == "" { tokens.removeLast() }
        var result: [LocalGitStatusEntry] = []
        var i = 0
        while i < tokens.count {
            let token = tokens[i]
            i += 1
            // 最短合法条目形如 " M a"（XY + 空格 + 路径）
            guard token.count >= 4 else { continue }
            let chars = Array(token)
            let x = chars[0], y = chars[1]
            guard chars[2] == " " else { continue }
            let path = String(chars.dropFirst(3))
            var original = ""
            if x == "R" || x == "C" || y == "R" || y == "C" {
                if i < tokens.count {
                    original = tokens[i]
                    i += 1
                }
            }
            result.append(LocalGitStatusEntry(path: path, originalPath: original,
                                              index: x, workTree: y))
        }
        return result
    }

    // MARK: 历史 / 分支

    static func log(root: String, limit: Int = 40) -> [GitCommit] {
        let r = run(root, ["log", "-n", "\(limit)", "--date=iso-strict",
                           "--pretty=format:%H\u{1f}%h\u{1f}%an\u{1f}%aI\u{1f}%s\u{1e}"])
        guard r.ok else { return [] }
        return parseLog(r.output)
    }

    /// 纯函数：解析 log 的 `\x1f` 字段 / `\x1e` 记录分隔格式
    static func parseLog(_ raw: String) -> [GitCommit] {
        var out: [GitCommit] = []
        for record in raw.components(separatedBy: "\u{1e}") {
            let f = record.components(separatedBy: "\u{1f}")
            guard f.count >= 5, !f[0].isEmpty else { continue }
            out.append(GitCommit(sha: f[0],
                                 message: f[4].trimmingCharacters(in: .whitespacesAndNewlines),
                                 author: f[2], date: DateUtil.localFromISO(f[3]), htmlUrl: ""))
        }
        return out
    }

    static func branches(root: String) -> [LocalGitBranch] {
        let r = run(root, ["for-each-ref",
                           "--format=%(refname:short)\u{1f}%(objectname)\u{1f}%(upstream:short)\u{1f}%(HEAD)",
                           "refs/heads"])
        guard r.ok else { return [] }
        var list: [LocalGitBranch] = []
        for line in r.output.components(separatedBy: "\n") where !line.isEmpty {
            let f = line.components(separatedBy: "\u{1f}")
            guard f.count >= 4, !f[0].isEmpty else { continue }
            list.append(LocalGitBranch(name: f[0], sha: f[1], upstream: f[2], isCurrent: f[3] == "*"))
        }
        return list.sorted {
            if $0.isCurrent != $1.isCurrent { return $0.isCurrent }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    // MARK: diff

    /// 工作区改动（相对 HEAD，含已暂存与未暂存）。未跟踪文件用 `--no-index` 补出 diff。
    static func workingDiff(root: String, paths: [String] = []) -> String {
        let hasHead = run(root, ["rev-parse", "--verify", "HEAD"]).ok
        var args = ["diff", "--no-color", "--no-ext-diff", "--no-renames"]
        if hasHead { args.append("HEAD") }
        // pathspec 太多会顶爆 ARG_MAX；超过阈值就退回全量 diff（内容仍会被 diffCap 截断）
        if !paths.isEmpty, paths.count <= 200 { args += ["--"] + paths }
        var diff = run(root, args, timeout: 40).output

        // 未跟踪文件不在 git diff 里，单独补给界面/AI 看
        let untracked = parsePorcelain(run(root, ["status", "--porcelain=v1", "-z", "--untracked-files=all"]).output)
            .filter { $0.isUntracked }
            .filter { paths.isEmpty || paths.contains($0.path) }
        for entry in untracked.prefix(20) {
            let one = run(root, ["diff", "--no-color", "--no-ext-diff", "--no-index", "--", "/dev/null", entry.path], timeout: 20)
            if !one.output.isEmpty {
                diff += "\n    (新文件) \(entry.path)\n" + String(one.output.prefix(40_000))
            }
        }
        return String(diff.prefix(diffCap))
    }

    static func stagedDiff(root: String, paths: [String] = []) -> String {
        var args = ["diff", "--cached", "--no-color", "--no-ext-diff"]
        if !paths.isEmpty { args += ["--"] + paths }
        return String(run(root, args, timeout: 30).output.prefix(diffCap))
    }

    static func showCommit(root: String, sha: String) -> String {
        let r = run(root, ["show", "--no-color", "--no-ext-diff", "--format=", sha], timeout: 40)
        return String(r.output.prefix(diffCap))
    }

    // MARK: 暂存 / 提交

    /// 只提交勾选的文件：先清空暂存区，再 `add -A` 勾选项，最后提交。
    /// 这样「没勾但之前已被暂存」的文件不会被顺带提交（内容仍留在工作区）。
    @discardableResult
    static func commit(root: String, message: String, entries: [LocalGitStatusEntry]) throws -> String {
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { throw LocalGitError.command("提交信息不能为空") }
        guard !entries.isEmpty else { throw LocalGitError.command("没有勾选要提交的文件") }
        guard entries.count <= 1000 else {
            throw LocalGitError.command("改动文件太多（超过 1000 个），请在终端提交，或先把构建产物加进 .gitignore")
        }

        let hasHead = run(root, ["rev-parse", "--verify", "HEAD"]).ok
        if hasHead {
            let reset = run(root, ["reset", "-q"])
            guard reset.ok else { throw LocalGitError.command(reset.combined) }
        }
        let paths = Array(Set(entries.flatMap { $0.pathspec })).sorted()
        let add = run(root, ["add", "-A", "--"] + paths, timeout: 60)
        guard add.ok else { throw LocalGitError.command(add.combined) }

        let commit = run(root, ["commit", "-m", msg], timeout: 60)
        guard commit.ok else { throw LocalGitError.command(commit.combined) }
        return run(root, ["rev-parse", "HEAD"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 分支 / 合并 / 远端

    static func checkout(root: String, branch: String) throws {
        let r = run(root, ["checkout", branch], timeout: 60)
        guard r.ok else { throw LocalGitError.command(r.combined) }
    }

    static func createBranch(root: String, name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LocalGitError.command("分支名不能为空") }
        let bad = CharacterSet(charactersIn: " ~^:?*[\\")
        guard trimmed.rangeOfCharacter(from: bad) == nil, !trimmed.hasPrefix("-")
        else { throw LocalGitError.command("分支名不能包含空格或 ~^:?*[\\ 等字符") }
        let r = run(root, ["checkout", "-b", trimmed], timeout: 60)
        guard r.ok else { throw LocalGitError.command(r.combined) }
    }

    static func deleteBranch(root: String, name: String) throws {
        let r = run(root, ["branch", "-d", name])
        guard r.ok else { throw LocalGitError.command(r.combined) }
    }

    static func merge(root: String, branch: String) throws -> LocalGitMergeResult {
        let r = run(root, ["merge", "--no-edit", branch], timeout: 120)
        let conflicts = conflictPaths(root)
        if r.ok {
            let text = r.combined
            return LocalGitMergeResult(ok: true,
                                       summary: text.isEmpty ? "已合并 \(branch)" : text,
                                       conflicts: [], 
                                       alreadyUpToDate: text.contains("Already up to date"),
                                       fastForward: text.contains("Fast-forward"))
        }
        if !conflicts.isEmpty {
            return LocalGitMergeResult(ok: false,
                                       summary: "合并 \(branch) 产生 \(conflicts.count) 个冲突文件，处理完再提交，或点「中止合并」",
                                       conflicts: conflicts, alreadyUpToDate: false, fastForward: false)
        }
        throw LocalGitError.command(r.combined)
    }

    static func abortMerge(root: String) throws {
        let r = run(root, ["merge", "--abort"])
        guard r.ok else { throw LocalGitError.command(r.combined) }
    }

    static func pull(root: String) throws -> LocalGitMergeResult {
        let r = run(root, ["pull", "--no-rebase", "--no-edit"], timeout: 180)
        let conflicts = conflictPaths(root)
        if r.ok {
            return LocalGitMergeResult(ok: true, summary: r.combined, conflicts: [],
                                       alreadyUpToDate: r.combined.contains("Already up to date"),
                                       fastForward: r.combined.contains("Fast-forward"))
        }
        if !conflicts.isEmpty {
            return LocalGitMergeResult(ok: false,
                                       summary: "拉取后产生 \(conflicts.count) 个冲突文件",
                                       conflicts: conflicts, alreadyUpToDate: false, fastForward: false)
        }
        throw LocalGitError.command(r.combined)
    }

    static func push(root: String) throws {
        let r = run(root, ["push"], timeout: 180)
        guard r.ok else { throw LocalGitError.command(r.combined) }
    }

    static func fetch(root: String) throws {
        let r = run(root, ["fetch", "--all", "--prune"], timeout: 180)
        guard r.ok else { throw LocalGitError.command(r.combined) }
    }

    /// 合并冲突文件（`--diff-filter=U`）；没有冲突时返回空数组
    static func conflictPaths(_ root: String) -> [String] {
        let r = run(root, ["diff", "--name-only", "--diff-filter=U", "-z"])
        guard r.ok else { return [] }
        return r.output.components(separatedBy: "\u{00}").filter { !$0.isEmpty }
    }
}
