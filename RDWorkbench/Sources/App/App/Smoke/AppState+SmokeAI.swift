// AI 相关无 UI 自检入口：--ai-smoke、--chief-smoke、--skill-smoke、--chat-smoke。
//
// 分层位置：App/Smoke/ 下的 extension AppState，只在 AppState.init() 收到对应参数时调用，跑完 exit。
// 维护注意：ai / chief / skill 会真实调模型（消耗 token），chat 会建测试会话再删；
// 输出前缀 SMOKE_AI / SMOKE_CHIEF / SMOKE_SKILL / SMOKE_CHAT 被 tests/run-tests.sh 断言；
// markdownProbe 是 --ai-smoke 里顺带校验 Markdown 解析器的探针，只在本文件用。

import Foundation

extension AppState {

    /// 无 UI 自检：会话化聊天（建表迁移 → 新建 → 存取 → 自动命名 → 搜索 → 删除）
    func runChatSmoke() {
        let s = store
        print("SMOKE_CHAT sessions0=\(s.chatSessions.count) active=\(s.activeChatId)")
        let id = s.createChatSession(title: "新的对话")
        s.setActiveChatSession(id)
        s.saveChat(session: id, items: [("user", "订单重构今天有哪些任务要跟进？", ""), ("assistant", "今天有 3 个任务要跟进。", "")])
        let loaded = s.loadChat(session: id)
        print("SMOKE_CHAT created=\(id) msgs=\(loaded.count) first=\(loaded.first?.text.prefix(10) ?? "")")
        s.touchChatSession(id, title: "订单重构排期")
        let hitTitle = s.searchChatSessions("订单重构")
        let hitBody = s.searchChatSessions("要跟进")
        print("SMOKE_CHAT rename→search titleHits=\(hitTitle.count) bodyHits=\(hitBody.count)")
        s.deleteChatSession(id)
        print("SMOKE_CHAT afterDelete sessions=\(s.chatSessions.count) active=\(s.activeChatId) activeExists=\(s.chatSessions.contains { $0.id == s.activeChatId })")
        Foundation.exit(0)
    }

    /// 无 UI 自检：验证 Agent → 模板 → 模型调用 → 留痕的完整链路
    func runAISmoke() {
        Task { @MainActor in
            guard let agent = store.agent(slug: "code-review") else {
                print("SMOKE_AI: 未找到 Agent，可能是迁移未执行")
                Foundation.exit(1)
            }
            print("SMOKE_AI agent=\(agent.name) enabled=\(agent.enabled)")
            let context = "## 项目进度\n" + AIContext.projects(store.projects) + "\n\n## 任务列表\n" + AIContext.tasks(store.tasks)
            do {
                print("SMOKE_MD \(markdownProbe())")
                let started = Date()
                var firstChunkAt: Double = 0
                let outcome = try await AgentRunner.streamInto(slug: "code-review", context: context, input: "冒烟自检",
                                                               store: store) { partial in
                    if firstChunkAt == 0 && partial.contains("##") {
                        firstChunkAt = Date().timeIntervalSince(started)
                    }
                }
                print("SMOKE_AI streamed=\(outcome.content.count)字 first_formatted=\(String(format: "%.1f", firstChunkAt))s total=\(String(format: "%.1f", outcome.duration))s")
                print("SMOKE_AI tokens=\(outcome.tokens) runs=\(store.aiRuns.count)")
                // 留痕自检：成功跑完必须能在 ai_runs 里看到这次调用（模型 / tokens / 耗时真实写库）
                guard let last = store.aiRuns.first else {
                    print("SMOKE_AI trace=missing（运行没有写 ai_runs）")
                    Foundation.exit(1)
                }
                print("SMOKE_AI trace agent=\(last.agentName) model=\(last.model) tokens=\(last.tokens) duration=\(String(format: "%.1f", last.duration))s out=\(last.output.count)字")
                print("SMOKE_AI head=\(String(outcome.content.prefix(120)).replacingOccurrences(of: "\n", with: " "))")
                print("SMOKE_AI done")
                Foundation.exit(0)
            } catch {
                print("SMOKE_AI error=\(error.localizedDescription)")
                Foundation.exit(1)
            }
        }
    }

    /// 管家一句话冒烟（--chief-smoke="创建一个任务…"）：用真实提示词+上下文走一轮，
    /// 打印模型给出的动作并实际执行确认类动作，最后核对落库结果
    func runChiefSmoke() {
        Task { @MainActor in
            let arg = CommandLine.arguments.first { $0.hasPrefix("--chief-smoke") } ?? ""
            let text = arg.contains("=")
                ? String(arg.split(separator: "=", maxSplits: 1).last ?? "")
                : "帮我创建一个任务"
            let agent = store.agent(slug: "chief-steward")
            let system = (agent?.prompt.isEmpty == false) ? agent!.prompt : ChiefContext.defaultPrompt
            let payload = "【工作台实时数据】\n" + ChiefContext.build(store: store)
                + "\n\n【本轮输入】\n" + text
            print("SMOKE_CHIEF input=\(text)")

            // 新内核：结构化工具调用闭环（模型支持时优先）
            if await AgentEngine.toolsAvailable() {
                print("SMOKE_CHIEF mode=tools")
                var hooks = AgentEngine.Hooks()
                hooks.onStatus = { s in print("SMOKE_CHIEF status=\(s)") }
                hooks.onToolDone = { a, line in print("SMOKE_CHIEF tool kind=\(a.kind) line=\(line)") }
                hooks.onConfirm = { a in print("SMOKE_CHIEF confirm kind=\(a.kind) args=\(a.args)") }
                hooks.onOptions = { q, opts in print("SMOKE_CHIEF ask question=\(q) options=\(opts.joined(separator: " / "))") }
                let engine = AgentEngine(store: store, hooks: hooks)
                let out = await engine.run(system: system, userText: text, history: [], model: nil)
                print("SMOKE_CHIEF rounds=\(out.rounds) fallback=\(out.usedFallback) asked=\(out.askedUser)")
                print("SMOKE_CHIEF reply=\(String(out.text.prefix(400)).replacingOccurrences(of: "\n", with: " ⏎ "))")
                for a in out.pendingConfirm {
                    let r = await ChiefExecutor.performAsync(a, store: store)
                    print("SMOKE_CHIEF result=\(r)")
                    if a.kind == "create_task",
                       let t = store.tasks.first(where: { $0.title == (a.args["title"] ?? "") }) {
                        let pn = store.projects.first { $0.id == t.projectId }?.name ?? "无"
                        print("SMOKE_CHIEF row id=\(t.id) title=\(t.title) projectId=\(t.projectId)(\(pn)) assignee=\(t.assignee) priority=\(t.priority) due=\(t.dueDate) status=\(t.status)")
                    }
                }
                print("SMOKE_CHIEF done")
                Foundation.exit(0)
            }
            print("SMOKE_CHIEF mode=text-fallback")
            do {
                let res = try await AIClient.chat(system: system, user: payload,
                                                  model: nil, maxTokens: 2000)
                let (clean, actions) = ChiefActionParser.extract(from: res.content)
                print("SMOKE_CHIEF reply=\(String(clean.prefix(400)).replacingOccurrences(of: "\n", with: " ⏎ "))")
                print("SMOKE_CHIEF actions=\(actions.count)")
                for a in actions {
                    print("SMOKE_CHIEF kind=\(a.kind) auto=\(a.isAuto) label=\(a.summary) args=\(a.args)")
                    if a.kind == "ask_user" {
                        print("SMOKE_CHIEF ask question=\(a.args["question"] ?? "") options=\(a.args["options"] ?? "")")
                        continue
                    }
                    let r = await ChiefExecutor.performAsync(a, store: store)
                    print("SMOKE_CHIEF result=\(r)")
                    if a.kind == "create_task",
                       let t = store.tasks.first(where: { $0.title == (a.args["title"] ?? "") }) {
                        let pn = store.projects.first { $0.id == t.projectId }?.name ?? "无"
                        print("SMOKE_CHIEF row id=\(t.id) title=\(t.title) projectId=\(t.projectId)(\(pn)) assignee=\(t.assignee) priority=\(t.priority) due=\(t.dueDate) status=\(t.status) detail=\(t.detail)")
                    }
                }
                Foundation.exit(actions.isEmpty ? 1 : 0)
            } catch {
                print("SMOKE_CHIEF error=\(error.localizedDescription)")
                Foundation.exit(1)
            }
        }
    }

    /// 技能执行冒烟：跑一遍第一个启用的技能（--skill-smoke[=技能名]），验证步骤+白名单+模板链路
    func runSkillSmoke() {
        Task { @MainActor in
            let arg = CommandLine.arguments.first { $0.hasPrefix("--skill-smoke") } ?? ""
            let wanted = arg.contains("=") ? String(arg.split(separator: "=").last ?? "").trimmingCharacters(in: .whitespaces) : ""
            let pool = store.stewardSkills.filter { $0.enabled == 1 }
            guard let skill = wanted.isEmpty ? pool.first : pool.first(where: { $0.name.contains(wanted) || $0.slug.contains(wanted) }) else {
                print("SMOKE_SKILL: 没有可运行的技能（库为空或全部停用）")
                Foundation.exit(1)
            }
            print("SMOKE_SKILL skill=\(skill.name) tools=\(StewardTools.knownTools(skill).joined(separator: ",")) template=\(skill.template.isEmpty ? "无" : skill.template)")
            let started = Date()
            let out = await SkillRunner.run(skill, input: "冒烟自检：按技能步骤跑一遍，给出简短结论", store: store)
            print("SMOKE_SKILL duration=\(String(format: "%.1f", Date().timeIntervalSince(started)))s trace=\(out.trace.count)步")
            for t in out.trace { print("SMOKE_SKILL trace | \(t)") }
            print("SMOKE_SKILL text=\(String(out.text.prefix(300)).replacingOccurrences(of: "\n", with: " "))")
            for (i, raw) in out.rawRounds.enumerated() {
                print("SMOKE_SKILL raw#\(i)=\(String(raw.prefix(500)).replacingOccurrences(of: "\n", with: " ⏎ "))")
            }
            print("SMOKE_SKILL done ok=\(out.ok)")
            Foundation.exit(out.ok ? 0 : 1)
        }
    }

    /// 校验 Markdown 解析器对标题/表格/代码块/列表的分类是否正确
    private func markdownProbe() -> String {
        let sample = """
        # 标题

        段落文字。

        | 级别 | 位置 |
        | --- | --- |
        | 严重 | a.swift |

        ```swift
        let a = 1
        ```

        - 第一项
        - 第二项

        > 引用一句话
        """
        let kinds = MDParser.parse(sample).map { b -> String in
            switch b {
            case .heading: return "heading"
            case .paragraph: return "para"
            case .code: return "code"
            case .bullet: return "list"
            case .table: return "table"
            case .quote: return "quote"
            case .divider: return "hr"
            }
        }
        return "blocks=\(kinds.joined(separator: ","))"
    }
}
