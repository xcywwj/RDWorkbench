import Foundation

// 本地 Git 的无 UI 自检入口：--git-local-smoke
//
// 分层位置：App/Smoke/ 下的 extension AppState，只在 AppState.init() 收到参数时调用，跑完 exit。
// 覆盖：空文件夹 / 非仓库 被拒绝 → git init 后探测通过 → 未跟踪文件 → 提交 → 分支 → 合并。
// 全部在临时目录里跑，不碰真实仓库、不写 workbench.db。
// 输出前缀 SMOKE_GIT_LOCAL 被 tests/run-tests.sh 断言，日志格式不要动。

extension AppState {
    /// 手动验收：--git-commit-msg-smoke=<仓库目录>
    /// 用该仓库当前改动真实调用一次模型，验证「AI 生成提交信息」链路（会消耗 token）。
    func runGitCommitMessageSmoke(path: String) {
        Task { @MainActor in
            do {
                let st = try LocalGitService.status(root: path)
                guard !st.entries.isEmpty else {
                    print("SMOKE_COMMIT_MSG error=工作区没有改动")
                    Foundation.exit(1)
                }
                let paths = Array(Set(st.entries.flatMap { $0.pathspec })).sorted()
                let diff = LocalGitService.workingDiff(root: path, paths: paths)
                let text = try await CommitMessageAI.generate(branch: st.branch, entries: st.entries,
                                                              diff: diff, store: self.store)
                let subject = text.components(separatedBy: "\n").first ?? ""
                print("SMOKE_COMMIT_MSG ok=1 chars=\(text.count) files=\(st.entries.count)")
                print("SMOKE_COMMIT_MSG subject=\(subject)")
                Foundation.exit(0)
            } catch {
                print("SMOKE_COMMIT_MSG error=\(error.localizedDescription)")
                Foundation.exit(1)
            }
        }
    }

    func runGitLocalSmoke() {
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let base = fm.temporaryDirectory.appendingPathComponent("wb-git-local-smoke-\(UUID().uuidString)")
            var failures = 0

            func check(_ name: String, _ ok: Bool, _ detail: String = "") {
                print("SMOKE_GIT_LOCAL \(name)=\(ok ? "ok" : "FAILED")\(detail.isEmpty ? "" : " \(detail)")")
                if !ok { failures += 1 }
            }

            defer {
                if ProcessInfo.processInfo.environment["WB_GIT_SMOKE_KEEP"] == nil {
                    try? fm.removeItem(at: base)
                }
            }

            do {
                try fm.createDirectory(at: base, withIntermediateDirectories: true)

                // 1) 空文件夹必须被拒绝
                let empty = base.appendingPathComponent("empty")
                try fm.createDirectory(at: empty, withIntermediateDirectories: true)
                var emptyReason = ""
                do { _ = try LocalGitService.probe(path: empty.path) }
                catch { emptyReason = error.localizedDescription }
                check("probe-empty", emptyReason.contains("空"), emptyReason)

                // 2) 有文件但没有 .git 的文件夹必须被拒绝
                let plain = base.appendingPathComponent("plain")
                try fm.createDirectory(at: plain, withIntermediateDirectories: true)
                try "hello\n".write(to: plain.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
                var plainReason = ""
                do { _ = try LocalGitService.probe(path: plain.path) }
                catch { plainReason = error.localizedDescription }
                check("probe-plain", plainReason.contains("Git"), plainReason)

                // 3) 初始化一个真实仓库（能通过探测）
                let work = base.appendingPathComponent("demo")
                try fm.createDirectory(at: work, withIntermediateDirectories: true)
                try "# demo\n".write(to: work.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
                _ = LocalGitService.run(work.path, ["init", "-q"])
                _ = LocalGitService.run(work.path, ["config", "user.email", "smoke@local"])
                _ = LocalGitService.run(work.path, ["config", "user.name", "Smoke"])

                let probe = try LocalGitService.probe(path: work.path)
                // 临时目录在 /var 下，git 返回的 toplevel 是解析后的 /private/var；比较前统一解析软链
                let expectedRoot = (work.path as NSString).resolvingSymlinksInPath
                let actualRoot = (probe.root as NSString).resolvingSymlinksInPath
                check("probe-repo", actualRoot == expectedRoot, "root=\(probe.root)")

                // 4) 未跟踪文件 → 提交 → 工作区干净
                let before = try LocalGitService.status(root: probe.root)
                check("status-untracked", before.entries.count == 1 && before.entries[0].isUntracked,
                      "count=\(before.entries.count)")
                let sha = try LocalGitService.commit(root: probe.root, message: "初始提交", entries: before.entries)
                check("commit", !sha.isEmpty, "sha=\(sha.prefix(7))")
                let after = try LocalGitService.status(root: probe.root)
                check("status-clean", after.isClean, "count=\(after.entries.count)")
                let logs = LocalGitService.log(root: probe.root, limit: 5)
                check("log", logs.count == 1 && logs.first?.message == "初始提交", "count=\(logs.count)")

                // 5) 分支 → 提交 → 切回 → 合并（快进）
                let mainBranch = after.branch
                try LocalGitService.createBranch(root: probe.root, name: "feature/smoke")
                try "feature\n".write(to: work.appendingPathComponent("feature.txt"),
                                      atomically: true, encoding: .utf8)
                let onFeature = try LocalGitService.status(root: probe.root)
                _ = try LocalGitService.commit(root: probe.root, message: "feat: 新增 feature.txt",
                                               entries: onFeature.entries)
                try LocalGitService.checkout(root: probe.root, branch: mainBranch)
                let merge = try LocalGitService.merge(root: probe.root, branch: "feature/smoke")
                let merged = fm.fileExists(atPath: work.appendingPathComponent("feature.txt").path)
                check("merge", merge.ok && merged, "ff=\(merge.fastForward)")

                let branches = LocalGitService.branches(root: probe.root)
                check("branches", branches.count >= 2 && branches.contains { $0.isCurrent && $0.name == mainBranch },
                      "count=\(branches.count)")

                print("SMOKE_GIT_LOCAL done")
                Foundation.exit(failures == 0 ? 0 : 1)
            } catch {
                print("SMOKE_GIT_LOCAL error=\(error.localizedDescription)")
                Foundation.exit(1)
            }
        }
    }
}
