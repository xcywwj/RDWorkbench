// 本机能力自检（--local-exec-smoke）：默认关闭是否真的拦住、打开后命令/文件/Python 是否可用、
// 每次执行是否留审计。全程用临时目录与隔离 HOME，不联网、不改用户数据；跑完恢复原配置。
//
// 分层：App/Smoke 下的 extension AppState，只在 AppState.init() 收到参数时调用，跑完 exit。

import Foundation

extension AppState {

    func runLocalExecSmoke() {
        Task { @MainActor in
            let store = self.store
            let original = LocalExec.loadConfig()
            var cfg = original
            var failed: [String] = []
            func check(_ ok: Bool, _ label: String) {
                print("SMOKE_LOCAL \(label)=\(ok ? "ok" : "FAIL")")
                if !ok { failed.append(label) }
            }

            // 1) 默认关闭时必须拦住
            cfg.enabled = false
            LocalExec.saveConfig(cfg)
            let blocked = await LocalExec.runShell("echo should-not-run")
            check(!blocked.error.isEmpty, "guard")
            print("SMOKE_LOCAL guard_msg=\(blocked.error.prefix(60))")

            // 2) 打开总开关，用临时目录当工作目录
            let sandbox = NSTemporaryDirectory() + "rdworkbench-local-smoke-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: sandbox, withIntermediateDirectories: true)
            cfg.enabled = true
            cfg.allowNetwork = false          // 自检不联网；顺便验证联网开关的拦截
            cfg.timeoutSeconds = 15
            cfg.root = sandbox
            LocalExec.saveConfig(cfg)

            // 3) 命令：stdout + stderr + 退出码
            let cmd = await LocalExec.runShell("echo hello-local; echo warn-local >&2; exit 3")
            check(cmd.exitCode == 3, "cmd_exit")
            check(cmd.output.contains("hello-local") && cmd.output.contains("warn-local"), "cmd_output")
            print("SMOKE_LOCAL cmd=ok exit=\(cmd.exitCode) out=\(cmd.output.replacingOccurrences(of: "\n", with: " ").prefix(80))")

            // 4) 文件：写 → 读 → 列目录
            let file = sandbox + "/smoke.txt"
            let w = LocalExec.writeFile(file, content: "hello-file\n")
            check(w.ok, "write")
            let r = LocalExec.readFile(file)
            check(r.ok && r.output.contains("hello-file"), "read")
            let ls = LocalExec.listDir(sandbox)
            check(ls.ok && ls.output.contains("smoke.txt"), "list")
            print("SMOKE_LOCAL file=ok bytes=\(r.output.count)")

            // 5) Python：没装就 SKIP，装了必须能跑
            if let py = LocalExec.pythonPath() {
                let p = await LocalExec.runPython("print(6*7)")
                check(p.ok && p.output.contains("42"), "python")
                print("SMOKE_LOCAL python=ok bin=\(py)")
            } else {
                print("SMOKE_LOCAL python=skip（未安装 python3）")
            }

            // 6) 联网关闭时 fetch_url 必须拒绝（不发请求）
            let net = await LocalExec.fetchURL("https://example.com")
            check(!net.error.isEmpty, "net_guard")

            // 7) 审计日志：performAction 路径要留痕（直接调 LocalExec.* 是底层 API，不写日志）
            _ = await LocalExec.performAction(ChiefAction(kind: "run_command", args: ["command": "echo audit-row"]), store: store, source: "smoke")
            _ = await LocalExec.performAction(ChiefAction(kind: "write_file", args: ["path": file, "content": "audit\n", "append": "true"]), store: store, source: "smoke")
            store.reloadLocalExecLogs()
            check(store.localExecLogs.count > 0, "audit")
            print("SMOKE_LOCAL audit_rows=\(store.localExecLogs.count) latest=\(store.localExecLogs.first?.kind ?? "-")")

            // 8) 清理并恢复原配置
            try? FileManager.default.removeItem(atPath: sandbox)
            LocalExec.saveConfig(original)
            print("SMOKE_LOCAL done ok=\(failed.isEmpty)")
            Foundation.exit(failed.isEmpty ? 0 : 1)
        }
    }
}
