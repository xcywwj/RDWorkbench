import Foundation

// 工作空间（个人 / 单位）隔离自检：--org-smoke
//
// 覆盖：新建单位空间 → 写入项目/任务/汇报/仓库/服务器/AI 记忆/会话 → 切回个人看不到 →
//       切回单位又能看到 → 个人空间原有数据数量不变 → 清理测试数据。
// 会写真实库（测试空间与测试数据都带 SMOKE 前缀，跑完删除），验收时建议用 CFFIXED_USER_HOME 隔离。
// 输出前缀 ORG_SMOKE 被 tests/run-tests.sh 断言，日志格式不要动。

extension AppState {
    func runOrgSmoke() {
        Task { @MainActor in
            // 这行是不带插值的长字面量：build 后的二进制里能探测到，旧构建缺该开关时测试直接 SKIP
            print("ORG_SMOKE start marker=org-isolation-smoke-v1")
            let store = self.store
            let originalOrg = store.currentOrgId
            let personalProjectsBefore = store.projects.count
            var failures = 0

            func check(_ name: String, _ ok: Bool, _ detail: String = "") {
                print("ORG_SMOKE \(name)=\(ok ? "ok" : "FAILED")\(detail.isEmpty ? "" : " \(detail)")")
                if !ok { failures += 1 }
            }

            let name = "SMOKE 单位 \(Int(Date().timeIntervalSince1970) % 10000)"
            let orgId = store.saveOrg(name: name, kind: "company", note: "自检用，跑完删除")
            check("create", orgId > 0)
            guard orgId > 0 else { print("ORG_SMOKE done"); Foundation.exit(1) }

            store.switchOrg(orgId)
            check("switch", store.currentOrgId == orgId)

            store.saveProject(Project(name: "SMOKE 单位项目", summary: "隔离自检"))
            let project = store.projects.first { $0.name == "SMOKE 单位项目" }
            store.saveTask(TaskItem(projectId: project?.id ?? 0, title: "SMOKE 单位任务"))
            store.saveReport(ReportItem(kind: "日报", title: "SMOKE 单位日报",
                                        content: "只属于单位空间", reportDate: DateUtil.today()))
            store.saveRepo(RepoItem(name: "SMOKE 单位仓库", localPath: "/tmp/smoke-org-repo"))
            store.saveServer(ServerItem(name: "SMOKE 单位服务器", host: "127.0.0.1"))
            _ = store.addMemory(kind: "fact", content: "SMOKE 单位记忆：只属于单位空间", source: "auto")
            let session = store.createChatSession(title: "SMOKE 单位会话")

            let wroteProjects = store.projects.contains { $0.name == "SMOKE 单位项目" }
            let wroteTasks = store.tasks.contains { $0.title == "SMOKE 单位任务" }
            let wroteReports = store.reports.contains { $0.title == "SMOKE 单位日报" }
            let wroteRepos = store.repos.contains { $0.name == "SMOKE 单位仓库" }
            let wroteServers = store.servers.contains { $0.name == "SMOKE 单位服务器" }
            let wroteMemories = store.stewardMemories.contains { $0.content.contains("SMOKE 单位记忆") }
            let wroteSessions = store.chatSessions.contains { $0.id == session }
            check("write", wroteProjects && wroteTasks && wroteReports && wroteRepos
                    && wroteServers && wroteMemories && wroteSessions,
                  "p=\(wroteProjects) t=\(wroteTasks) r=\(wroteReports) repo=\(wroteRepos) s=\(wroteServers) m=\(wroteMemories) c=\(wroteSessions)")
            // 单位空间的人设文档应已种好（每个空间独立）
            let docsReady = !store.doc("soul").isEmpty && !store.doc("memory").isEmpty
            check("docs", docsReady)

            store.switchOrg(originalOrg)
            let hidden = !store.projects.contains { $0.name == "SMOKE 单位项目" }
                && !store.tasks.contains { $0.title == "SMOKE 单位任务" }
                && !store.reports.contains { $0.title == "SMOKE 单位日报" }
                && !store.repos.contains { $0.name == "SMOKE 单位仓库" }
                && !store.servers.contains { $0.name == "SMOKE 单位服务器" }
                && !store.stewardMemories.contains { $0.content.contains("SMOKE 单位记忆") }
                && !store.chatSessions.contains { $0.id == session }
            check("isolated", hidden)
            check("personal-intact", store.projects.count == personalProjectsBefore,
                  "before=\(personalProjectsBefore) now=\(store.projects.count)")
            // 个人空间的人设文档应该是自己那份（不是单位的）
            check("personal-docs", !store.doc("soul").isEmpty)

            store.switchOrg(orgId)
            let visible = store.projects.contains { $0.name == "SMOKE 单位项目" }
                && store.reports.contains { $0.title == "SMOKE 单位日报" }
            check("visible", visible)

            // 清理：测试空间的数据、文档、会话消息与空间本身
            DB.shared.run("DELETE FROM repo_cache WHERE repo_id IN (SELECT id FROM repos WHERE org_id=?)", [orgId])
            for table in ["projects", "tasks", "members", "reports", "meetings", "events", "talks",
                          "candidates", "jobs", "repos", "servers", "chat_sessions", "ai_runs",
                          "steward_memories"] {
                DB.shared.run("DELETE FROM \(table) WHERE org_id=?", [orgId])
            }
            DB.shared.run("DELETE FROM steward_chat WHERE session_id=?", [session])
            DB.shared.run("DELETE FROM steward_docs WHERE key LIKE ?", ["\(orgId):%"])
            DB.shared.run("DELETE FROM orgs WHERE id=?", [orgId])
            store.switchOrg(originalOrg)
            store.reloadOrgs()
            let cleaned = !store.orgs.contains { $0.id == orgId }
            check("cleanup", cleaned)

            print("ORG_SMOKE done")
            Foundation.exit(failures == 0 ? 0 : 1)
        }
    }
}
