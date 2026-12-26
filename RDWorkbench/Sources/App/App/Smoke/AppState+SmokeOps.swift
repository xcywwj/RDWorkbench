// 运维 / SFTP 的无 UI 自检入口：--ops-smoke、--sftp-smoke[=服务器名]。
//
// 分层位置：App/Smoke/ 下的 extension AppState，只在 AppState.init() 收到对应参数时调用，跑完 exit。
// 维护注意：自检会真的写库再删（SMOKE-local 服务器、远端临时文件），改流程必须保证收尾清理；
// 输出前缀 SMOKE_OPS / SMOKE_SFTP 被 tests/run-tests.sh 断言，日志格式不要动。

import Foundation

// MARK: - 无 UI 自检（--ops-smoke）
//
// 覆盖：服务器入库 → SSH 执行链路 → 操作记录落库 → 清理。
// 说明：运维 Agent 的指令集已迁到「AI 助手 → 运维」的 Agent 配置里（agents 表 module='ops'）。

extension AppState {
    func runOpsSmoke() {
        Task { @MainActor in
            let store = self.store
            let probeServer = ServerItem(name: "SMOKE-local", host: "127.0.0.1", port: 22,
                                         user: "nobody", note: "自动化自检，结束后删除")
            store.saveServer(probeServer)
            guard let saved = store.servers.first(where: { $0.name == "SMOKE-local" }) else {
                print("SMOKE_OPS insert=fail")
                Foundation.exit(1)
            }
            print("SMOKE_OPS insert=ok id=\(saved.id) host=\(saved.host):\(saved.port)")

            let r = await SSHClient.run(saved, command: "echo hi", timeout: 12)
            print("SMOKE_OPS ssh exit=\(r.exitCode) duration=\(String(format: "%.1f", r.duration))")
            print("SMOKE_OPS ssh output=\(r.output.replacingOccurrences(of: "\n", with: " ").prefix(140))")

            store.addServerCommand(ServerCommand(serverId: saved.id, serverName: saved.name,
                                                 command: "echo hi", output: r.output,
                                                 exitCode: Int(r.exitCode), duration: r.duration,
                                                 source: "smoke"))
            let records = store.commands(for: saved.id).count
            print("SMOKE_OPS records=\(records)")

            let status = await SSHClient.testConnect(saved)
            store.updateServerStatus(saved.id, status)
            print("SMOKE_OPS testConnect=\(status)")

            store.deleteServer(saved.id)
            let cleaned = store.servers.allSatisfy { $0.name != "SMOKE-local" }
            print("SMOKE_OPS cleaned=\(cleaned)")
            print("SMOKE_OPS done")
            Foundation.exit(0)
        }
    }
}

// MARK: - 无 UI 自检（--sftp-smoke[=服务器名]）
//
// 覆盖：列目录 → 上传 → 远端可见 → 下载回来 → 内容一致 → 清理远端临时文件。

extension AppState {
    func runSFTPSmoke() {
        Task { @MainActor in
            let arg = CommandLine.arguments.first { $0.hasPrefix("--sftp-smoke") } ?? ""
            let name = arg.split(separator: "=", maxSplits: 1).last.map(String.init) ?? ""
            let target = store.servers.first { !name.isEmpty && $0.name == name }
                ?? store.servers.first
            guard let server = target else {
                print("SMOKE_SFTP no-server")
                Foundation.exit(1)
            }
            print("SMOKE_SFTP server=\(server.name) \(server.user)@\(server.host):\(server.port)")

            do {
                let home = try await ServerSFTP.resolve(server, path: "~")
                print("SMOKE_SFTP home=\(home)")

                let listed = try await ServerSFTP.list(server, path: home)
                print("SMOKE_SFTP list path=\(listed.path) count=\(listed.entries.count)")
                for e in listed.entries.prefix(5) {
                    print("SMOKE_SFTP entry \(e.isDir ? "d" : "-") \(e.size) \(e.perms) \(e.name)")
                }

                let tmpName = "rd-sftp-smoke-\(Int(Date().timeIntervalSince1970)).txt"
                let localIn = URL(fileURLWithPath: NSTemporaryDirectory() + tmpName)
                // 2MB：够慢，能验证下载进度的 tick 回调
                let body = String(repeating: "0123456789abcdef", count: 131_072)
                try body.write(to: localIn, atomically: true, encoding: .utf8)

                let up = try await ServerSFTP.upload(server, local: localIn, toRemoteDir: home)
                print("SMOKE_SFTP upload bytes=\(up)")

                let after = try await ServerSFTP.list(server, path: home)
                let found = after.entries.contains { $0.name == tmpName }
                print("SMOKE_SFTP remote-visible=\(found)")

                let localOut = URL(fileURLWithPath: NSTemporaryDirectory() + "down-" + tmpName)
                let started = Date()
                let down = try await ServerSFTP.download(server, remote: home + "/" + tmpName,
                                                         to: localOut, total: Int64(body.utf8.count)) { written in
                    print("SMOKE_SFTP tick \(written)")
                }
                let readBack = (try? String(contentsOf: localOut, encoding: .utf8)) ?? ""
                print("SMOKE_SFTP download bytes=\(down) match=\(readBack == body) secs=\(String(format: "%.2f", Date().timeIntervalSince(started)))")

                try await ServerSFTP.remove(server, path: home + "/" + tmpName)
                let final = try await ServerSFTP.list(server, path: home)
                print("SMOKE_SFTP cleaned=\(!final.entries.contains { $0.name == tmpName })")
                try? FileManager.default.removeItem(at: localIn)
                try? FileManager.default.removeItem(at: localOut)
                print("SMOKE_SFTP done")
            } catch {
                print("SMOKE_SFTP error=\(ServerSFTP.errorText(error))")
            }
            Foundation.exit(0)
        }
    }
}
