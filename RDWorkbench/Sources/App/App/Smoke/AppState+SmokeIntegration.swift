// 外部集成类无 UI 自检入口：--feishu-smoke / --feishu-echo、--git-digest、--backup-export、--smoke。
//
// 分层位置：App/Smoke/ 下的 extension AppState，只在 AppState.init() 收到对应参数时调用，跑完 exit。
// 维护注意：飞书自检会建长连接等收帧（12 秒 / 900 秒）；备份自检只导出 + 解包校验，不执行 restore；
// 除飞书临时凭证外这里不应写业务数据；输出前缀 SMOKE_* 被 tests/run-tests.sh 断言。

import Foundation

extension AppState {

    /// 无 UI 自检：飞书长连接链路（--feishu-smoke=cli_xxx:secret 可临时覆盖凭证并保存）
    func runFeishuSmoke() {
        let arg = CommandLine.arguments.first { $0.hasPrefix("--feishu-smoke") } ?? ""
        if arg.contains("=") {
            let pair = String(arg.split(separator: "=", maxSplits: 1).last ?? "").split(separator: ":", maxSplits: 1).map(String.init)
            guard pair.count == 2 else {
                print("SMOKE_FEISHU error=参数格式应为 --feishu-smoke=appId:secret")
                Foundation.exit(1)
            }
            var c = FeishuService.loadConfig()
            c.appId = pair[0]
            c.appSecret = pair[1]
            c.enabled = true
            FeishuService.saveConfig(c)
            print("SMOKE_FEISHU config saved appId=\(pair[0].prefix(6))***")
        }
        let c = FeishuService.loadConfig()
        guard !c.appId.isEmpty, !c.appSecret.isEmpty else {
            print("SMOKE_FEISHU error=未配置凭证（--feishu-smoke=appId:secret）")
            Foundation.exit(1)
        }
        print("SMOKE_FEISHU appId=\(c.appId) enabled=\(c.enabled)")
        Task { @MainActor in
            let svc = FeishuService.shared
            svc.smokeMode = true
            // 1. 凭证与网关连通性（token + endpoint）
            let r = await svc.testConnection()
            print("SMOKE_FEISHU probe=\(r)")
            guard r.hasPrefix("✅") else { Foundation.exit(1) }
            // 2. 建立长连接，等 12 秒收帧
            svc.start(store: store)
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            let connected = svc.state == .connected
            switch svc.state {
            case .connected: print("SMOKE_FEISHU ws=connected")
            case .connecting: print("SMOKE_FEISHU ws=still-connecting")
            case .error(let e): print("SMOKE_FEISHU ws=error \(e)")
            case .idle: print("SMOKE_FEISHU ws=idle")
            }
            print("SMOKE_FEISHU lastError=\(svc.lastError.isEmpty ? "-" : svc.lastError)")
            print("SMOKE_FEISHU done")
            svc.stop()
            Foundation.exit(connected ? 0 : 1)
        }
    }

    /// 无 UI 回声自检：连长连接 → 等你在飞书里给机器人发消息 → 原样回复并打印 API 结果。
    /// 用于判断「事件没推过来」还是「消息发不出去」：
    ///   - 打印 recv event=… ：说明事件订阅与长连接正常
    ///   - 打印 reply=ok     ：说明发送权限正常（权限不足时会给出飞书错误码）
    func runFeishuEcho() {
        let arg = CommandLine.arguments.first { $0.hasPrefix("--feishu-echo") } ?? ""
        if arg.contains("=") {
            let pair = String(arg.split(separator: "=", maxSplits: 1).last ?? "").split(separator: ":", maxSplits: 1).map(String.init)
            guard pair.count == 2 else {
                print("SMOKE_FEISHU error=参数格式应为 --feishu-echo=appId:secret")
                Foundation.exit(1)
            }
            var c = FeishuService.loadConfig()
            c.appId = pair[0]; c.appSecret = pair[1]; c.enabled = true
            FeishuService.saveConfig(c)
            print("SMOKE_FEISHU config saved appId=\(pair[0].prefix(6))***")
        }
        let c = FeishuService.loadConfig()
        guard !c.appId.isEmpty, !c.appSecret.isEmpty else {
            print("SMOKE_FEISHU error=未配置凭证（--feishu-echo=appId:secret）")
            Foundation.exit(1)
        }
        let waitSec: UInt64 = 900
        print("SMOKE_FEISHU echo-mode 等待 \(waitSec) 秒：请现在到飞书后台点「验证连接」，并给机器人发一条消息")
        Task { @MainActor in
            let svc = FeishuService.shared
            svc.echoMode = true
            let r = await svc.testConnection()
            print("SMOKE_FEISHU probe=\(r)")
            svc.start(store: store)
            try? await Task.sleep(nanoseconds: waitSec * 1_000_000_000)
            switch svc.state {
            case .connected: print("SMOKE_FEISHU ws=connected")
            case .connecting: print("SMOKE_FEISHU ws=still-connecting")
            case .error(let e): print("SMOKE_FEISHU ws=error \(e)")
            case .idle: print("SMOKE_FEISHU ws=idle")
            }
            print("SMOKE_FEISHU done")
            svc.stop()
            Foundation.exit(0)
        }
    }

    /// 无 UI 自检：Git 洞察（缓存模式，不联网），验证提交汇总与任务匹配链路
    func runGitDigest() {
        Task { @MainActor in
            let digest = await GitInsight.dailyDigest(store: store, online: false)
            print("SMOKE_GIT groups=\(digest.groups.count) matches=\(digest.matches.count) statusChanged=\(digest.statusChanged.count) overdue=\(digest.overdue.count)")
            for g in digest.groups {
                print("SMOKE_GIT repo=\(g.repo.name) commits3d=\(g.commits.count) err=\(g.error.isEmpty ? "-" : g.error)")
            }
            for m in digest.matches where !m.commits.isEmpty {
                print("SMOKE_GIT match 「\(m.task.title)」 hits=\(m.commits.count) e.g. \(m.commits.first?.headline.prefix(40) ?? "")")
            }
            print("SMOKE_GIT materialChars=\(digest.material.count)")
            Foundation.exit(0)
        }
    }

    /// 无 UI 自检：备份导出 → 解包校验（不执行 restore，不替换现有数据）
    func runBackupExport(_ path: String) {
        let url = URL(fileURLWithPath: path)
        do {
            let c = try BackupService.export(to: url, store: store)
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let size = (attrs?[.size] as? Int64) ?? 0
            print("SMOKE_BACKUP export ok size=\(size) projects=\(c.projects) tasks=\(c.tasks) mails=\(c.mails) skills=\(c.skills) wsFiles=\(c.workspaceFiles)")
            let out = FileManager.default.temporaryDirectory
                .appendingPathComponent("wb-bk-smoke-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
            let counts = try BackupService.inspect(url, outDir: out)
            print("SMOKE_BACKUP inspect ok projects=\(counts.projects) tasks=\(counts.tasks) resumeFiles=\(counts.resumeFiles) chatMsgs=\(counts.chatMessages)")
            try? FileManager.default.removeItem(at: out)
        } catch {
            print("SMOKE_BACKUP error=\(error.localizedDescription)")
        }
        Foundation.exit(0)
    }

    /// 命令行自检：验证 Git 拉取 → 缓存 → 读取的完整链路（隐藏模式，不影响正常 UI）
    func runSmokeCheck() {
        Task { @MainActor in
            guard let repo = store.repos.first else {
                print("SMOKE: 无仓库，自检跳过")
                Foundation.exit(1)
            }
            let vm = GitVM()
            await vm.sync(repo, store: store)
            print("SMOKE repo=\(repo.name)")
            print("SMOKE branches=\(vm.branches.count)")
            print("SMOKE commits=\(vm.commits.count)")
            print("SMOKE message=\(vm.message)")
            // 假阳性修复：拉取失败 / 一条提交都没有时必须非 0 退出，否则「自检通过」没有意义
            if vm.commits.isEmpty {
                print("SMOKE FAIL: 没有拉到提交（\(vm.message)）")
                Foundation.exit(1)
            }
            if !vm.commits.isEmpty, let firstBranch = vm.branches.first {
                await vm.selectBranch(repo, branch: firstBranch.name, store: store)
                print("SMOKE switch=\(firstBranch.name) commits=\(vm.commits.count)")
            }
            if let c = vm.commits.first {
                do {
                    let d = try await GitService.diff(repo, sha: c.sha)
                    let stats = GitService.parseDiff(d)
                    print("SMOKE diff_bytes=\(d.count) files=\(stats.count)")
                    if let s = stats.first { print("SMOKE sample_file=\(s.file) +\(s.added)/-\(s.removed)") }
                } catch {
                    print("SMOKE diff_error=\(error.localizedDescription)")
                }
            }
            let cachedAgain = store.cacheGet(repoId: repo.id, kind: "meta") ?? ""
            print("SMOKE cache_meta_bytes=\(cachedAgain.count)")
            print("SMOKE done")
            Foundation.exit(0)
        }
    }
}
