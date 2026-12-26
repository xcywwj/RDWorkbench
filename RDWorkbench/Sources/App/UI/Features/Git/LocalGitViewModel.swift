import SwiftUI

// 本地仓库页的视图模型：把 LocalGitService 的同步 git 调用挪到后台线程，结果发布给界面。
//
// 维护注意：
//   · git 命令是阻塞的（Process.waitUntilExit），不能在主线程直接调；统一走 offMain。
//   · 一次刷新要读 状态 / 分支 / 提交历史 三份数据，串行跑一遍再一起赋值，避免界面闪烁。
//   · 网络类操作（拉取/推送）超时更长，失败信息原样展示（git 的报错通常已经说清原因）。

@MainActor
final class LocalGitVM: ObservableObject {
    @Published var status: LocalGitStatus?
    @Published var branches: [LocalGitBranch] = []
    @Published var commits: [GitCommit] = []
    @Published var busy = false
    @Published var busyText = ""
    @Published var notice = ""
    @Published var error = ""
    @Published var mergeConflicts: [String] = []

    private var loadedPath = ""

    var isLoaded: Bool { status != nil }

    // MARK: 刷新

    func refresh(_ repo: RepoItem, quiet: Bool = false) async {
        guard repo.isLocal else { return }
        let root = repo.localPath
        if !quiet {
            busy = true
            busyText = "读取仓库状态…"
        }
        error = ""
        do {
            let snapshot = try await Self.offMain {
                let st = try LocalGitService.status(root: root)
                let bs = LocalGitService.branches(root: root)
                let lg = LocalGitService.log(root: root, limit: 40)
                return (st, bs, lg)
            }
            status = snapshot.0
            branches = snapshot.1
            commits = snapshot.2
            mergeConflicts = snapshot.0.conflicted.map { $0.path }
            loadedPath = root
            if !quiet || notice.isEmpty {
                let time = DateUtil.fmt.string(from: Date()).suffix(5)
                notice = "\(snapshot.0.branch) · \(snapshot.0.changedCount) 个改动 · 刷新于 \(time)"
            }
        } catch let err {
            status = nil
            branches = []
            commits = []
            error = err.localizedDescription
            notice = ""
        }
        busy = false
        busyText = ""
    }

    /// 目录被删除 / 换了位置时，刷新会报「文件夹不存在」，界面此时应该提示重新选择
    func needsRelink(_ repo: RepoItem) -> Bool {
        !repo.isLocal || !FileManager.default.fileExists(atPath: repo.localPath)
    }

    // MARK: 操作

    func checkout(_ repo: RepoItem, branch: String) async {
        await perform(repo, busy: "切换到 \(branch)…", okText: "已切换到 \(branch)") {
            try LocalGitService.checkout(root: repo.localPath, branch: branch)
            return "已切换到 \(branch)"
        }
    }

    func createBranch(_ repo: RepoItem, name: String) async -> Bool {
        await perform(repo, busy: "创建分支 \(name)…", okText: "已创建并切换到 \(name)") {
            try LocalGitService.createBranch(root: repo.localPath, name: name)
            return "已创建并切换到 \(name)"
        } != nil
    }

    func deleteBranch(_ repo: RepoItem, name: String) async {
        await perform(repo, busy: "删除分支 \(name)…", okText: "已删除分支 \(name)") {
            try LocalGitService.deleteBranch(root: repo.localPath, name: name)
            return "已删除分支 \(name)"
        }
    }

    func merge(_ repo: RepoItem, branch: String) async {
        busy = true
        busyText = "合并 \(branch)…"
        error = ""
        do {
            let result = try await Self.offMain { try LocalGitService.merge(root: repo.localPath, branch: branch) }
            mergeConflicts = result.conflicts
            if result.ok {
                notice = result.alreadyUpToDate ? "已经是最新的，无需合并" : "已合并 \(branch)"
            } else {
                notice = result.summary
            }
        } catch let err {
            error = err.localizedDescription
            mergeConflicts = []
        }
        busy = false
        busyText = ""
        await refresh(repo, quiet: true)
    }

    func abortMerge(_ repo: RepoItem) async {
        await perform(repo, busy: "中止合并…", okText: "已中止合并") {
            try LocalGitService.abortMerge(root: repo.localPath)
            return "已中止合并"
        }
        mergeConflicts = []
    }

    func pull(_ repo: RepoItem) async {
        busy = true
        busyText = "拉取中…"
        error = ""
        do {
            let result = try await Self.offMain { try LocalGitService.pull(root: repo.localPath) }
            mergeConflicts = result.conflicts
            notice = result.ok ? (result.alreadyUpToDate ? "已经是最新的" : "拉取完成") : result.summary
            if !result.ok { error = result.summary }
        } catch let err {
            error = err.localizedDescription
        }
        busy = false
        busyText = ""
        await refresh(repo, quiet: true)
    }

    func push(_ repo: RepoItem) async {
        await perform(repo, busy: "推送中…", okText: "已推送到远端") {
            try LocalGitService.push(root: repo.localPath)
            return "已推送到远端"
        }
    }

    func fetch(_ repo: RepoItem) async {
        await perform(repo, busy: "获取远端…", okText: "已获取远端最新状态") {
            try LocalGitService.fetch(root: repo.localPath)
            return "已获取远端最新状态"
        }
    }

    // MARK: 内部

    /// 统一「执行 → 成功提示 / 失败展示 → 刷新」的流程；返回成功提示（失败返回 nil）
    @discardableResult
    private func perform(_ repo: RepoItem, busy text: String, okText: String,
                         _ work: @escaping () throws -> String) async -> String? {
        busy = true
        busyText = text
        error = ""
        var result: String?
        do {
            result = try await Self.offMain(work)
            notice = result ?? okText
        } catch let err {
            error = err.localizedDescription
            notice = ""
        }
        busy = false
        busyText = ""
        await refresh(repo, quiet: true)
        return result
    }

    /// 把同步工作丢到后台；Swift 5 语言模式下闭包不强制 Sendable，这里只传值类型
    private static func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) { try work() }.value
    }
}
