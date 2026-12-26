// Store 的 AI 助手域读写：Agent 配置、运行记录、定时任务，以及总管事的文档/记忆/技能/会话。
//
// 会话放在这里是因为它属于总管事；activeChatId 的写权限收在 Store.swift 的 setActiveChatId 里，
// 外部改活跃会话仍走 setActiveChatSession(_:)。reloadSteward / reloadSchedules 是域内局部刷新，不刷全库。
// Agent 的配置入口统一在「AI 助手」，业务模块只负责运行，所以这里没有按模块拆表。
//
import Foundation

extension Store {

    // agents
    func saveAgent(_ a: AgentItem) {
        let now = DateUtil.now()
        if a.id == 0 {
            let slug = a.slug.isEmpty ? "agent-\(Int(Date().timeIntervalSince1970) % 100000)" : a.slug
            db.run("INSERT INTO agents(name,slug,icon,category,enabled,model,prompt,template,builtin,sort,created_at,updated_at,module,hint,commands) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                   [a.name, slug, a.icon, a.category, a.enabled, a.model, a.prompt, a.template, 0, 99, now, now, a.module, a.hint, a.commands])
        } else {
            db.run("UPDATE agents SET name=?,icon=?,category=?,enabled=?,model=?,prompt=?,template=?,module=?,hint=?,commands=?,updated_at=? WHERE id=?",
                   [a.name, a.icon, a.category, a.enabled, a.model, a.prompt, a.template, a.module, a.hint, a.commands, now, a.id])
        }
        reload()
    }

    func agents(in module: String) -> [AgentItem] {
        agents.filter { $0.module == module }
    }

    // MARK: 定时任务

    func reloadSchedules() {
        schedules = db.query("SELECT * FROM schedules ORDER BY id").map { r in
            ScheduleItem(id: Int64(r["id"] ?? "0") ?? 0, slug: r["slug"] ?? "",
                         name: r["name"] ?? "", detail: r["detail"] ?? "",
                         icon: r["icon"] ?? "timer",
                         intervalMinutes: Int(r["interval_minutes"] ?? "30") ?? 30,
                         enabled: Int(r["enabled"] ?? "1") ?? 1,
                         lastRun: r["last_run"] ?? "", lastResult: r["last_result"] ?? "",
                         createdAt: r["created_at"] ?? "")
        }
        objectWillChange.send()
    }

    func setScheduleEnabled(_ id: Int64, _ on: Bool) {
        db.run("UPDATE schedules SET enabled=? WHERE id=?", [on ? 1 : 0, id])
        reloadSchedules()
    }

    func setScheduleInterval(_ id: Int64, _ minutes: Int) {
        db.run("UPDATE schedules SET interval_minutes=? WHERE id=?", [max(minutes, 1), id])
        reloadSchedules()
    }

    func markScheduleRun(_ id: Int64, result: String) {
        db.run("UPDATE schedules SET last_run=?, last_result=? WHERE id=?", [DateUtil.now(), result, id])
        reloadSchedules()
    }

    func setAgentEnabled(_ id: Int64, _ on: Bool) {
        db.run("UPDATE agents SET enabled=? WHERE id=?", [on ? 1 : 0, id])
        reload()
    }

    func deleteAgent(_ id: Int64) {
        db.run("DELETE FROM agents WHERE id=? AND builtin=0", [id])
        reload()
    }

    func agent(slug: String) -> AgentItem? { agents.first { $0.slug == slug } }

    /// 标记 Agent 已并入技能库（记录保留，只是不再出现在配置列表）
    func markAgentMigrated(_ id: Int64) {
        db.run("UPDATE agents SET migrated=1, updated_at=? WHERE id=?", [DateUtil.now(), id])
        reload()
    }

    /// 仍可作为「任务模板」被 run_task 调用的 Agent（已迁移的不算，运维带采集命令的不算）
    var taskTemplateAgents: [AgentItem] {
        agents.filter { $0.slug != "chief-steward" && $0.enabled == 1 && $0.commands.isEmpty && $0.migrated == 0 }
    }

    // MARK: 总管事的人格文档 / 记忆 / 技能

    func reloadSteward() {
        var docs: [String: String] = [:]
        for r in db.query("SELECT * FROM steward_docs") {
            docs[r["key"] ?? ""] = r["content"] ?? ""
        }
        stewardDocs = docs
        // 取 500 条：判重和检索要看到尽量全的记忆（自动条目上限 160，manual 不设上限）
        stewardMemories = db.query("SELECT * FROM steward_memories WHERE org_id=\(currentOrgId) ORDER BY id DESC LIMIT 500").map { r in
            StewardMemory(id: Int64(r["id"] ?? "0") ?? 0, kind: r["kind"] ?? "fact",
                          content: r["content"] ?? "", source: r["source"] ?? "auto",
                          createdAt: r["created_at"] ?? "")
        }
        stewardSkills = db.query("SELECT * FROM steward_skills ORDER BY enabled DESC, id DESC").map(mapSkillRow)

        objectWillChange.send()
    }

    /// 人设/画像/长期记忆文档按空间独立：key 前缀 `orgId:`
    /// 个人空间兼容老库的裸 key（soul/user/memory 直接在字典里）
    func doc(_ key: String) -> String {
        if let v = stewardDocs[docKey(key)], !v.isEmpty { return v }
        if currentOrgId == personalOrgId { return stewardDocs[key] ?? "" }
        return ""
    }

    func setDoc(_ key: String, _ content: String) {
        let now = DateUtil.now()
        db.run("INSERT INTO steward_docs(key,content,updated_at) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET content=excluded.content, updated_at=excluded.updated_at",
               [docKey(key), content, now])
        reloadSteward()
    }

    /// 写入一条记忆（统一走 StewardMemories.add：归一化判重 + 相似合并 + 上限治理；
    /// 只有用户手动要求记的才追加 MEMORY.md，自动抽取只进表，避免文档/表两份口径）。
    /// 调用方都是主线程（总管事动作执行器），所以标 @MainActor。
    @MainActor
    @discardableResult
    func addMemory(kind: String = "fact", content: String, source: String = "auto") -> Bool {
        let ok = StewardMemories.add(kind: kind, content: content, source: source, store: self)
        // 手动记忆会顺带更新 MEMORY 文档；再刷一次让本轮注入立刻拿到新文档（不刷要等下一轮 reloadSteward）
        if ok, source == "manual" { reloadSteward() }
        return ok
    }

    func deleteMemory(_ id: Int64) {
        db.run("DELETE FROM steward_memories WHERE id=?", [id])
        reloadSteward()
    }

    /// 新增技能；同名/slug 重复则更新内容（对话中反复打磨同一个流程）
    /// - overwriteExec：用户在技能库手动保存时为 true，允许改空白名单；自动沉淀时为 false，只补空不覆盖
    @discardableResult
    func saveSkill(_ s: StewardSkill, overwriteExec: Bool = false) -> Int64 {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.saveSkill(s)); return s.id
        }
        let now = DateUtil.now()
        let slug = s.slug.isEmpty ? StewardDocs.slugify(s.name) : s.slug
        // 先按 slug 找，找不到再按「名称」兜底：从技能包/外部导入的同名技能 slug 可能不同，
        // 只按 slug 匹配会出现「面试复盘」两份。找到旧的就以旧行为准（保留 slug，只更新内容）。
        let wantedName = s.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exist = stewardSkills.first(where: { $0.slug == slug })
            ?? stewardSkills.first(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wantedName }) {
            let scope = (overwriteExec || exist.scope.isEmpty) ? (s.scope.isEmpty ? "general" : s.scope) : exist.scope
            let tools = (overwriteExec || exist.tools.isEmpty) ? s.tools : exist.tools
            let template = (overwriteExec || exist.template.isEmpty) ? s.template : exist.template
            // 本机执行授权：用户手动编辑（overwriteExec）时以表单为准；自动沉淀/文件同步只增不减，避免静默撤销授权
            let allowLocal = overwriteExec ? s.allowLocal : max(exist.allowLocal, s.allowLocal)
            db.run("UPDATE steward_skills SET name=?,summary=?,when_to_use=?,steps=?,scope=?,tools=?,template=?,allow_local=?,updated_at=? WHERE id=?",
                   [s.name, s.summary, s.whenToUse, s.steps, scope, tools, template, allowLocal, now, exist.id])
            reloadSteward()
            return exist.id
        }
        db.run("INSERT INTO steward_skills(slug,name,summary,when_to_use,steps,source,enabled,uses,scope,tools,template,allow_local,created_at,updated_at) VALUES(?,?,?,?,?,?,1,0,?,?,?,?,?,?)",
               [slug, s.name, s.summary, s.whenToUse, s.steps, s.source.isEmpty ? "auto" : s.source,
                s.scope.isEmpty ? "general" : s.scope, s.tools, s.template, s.allowLocal, now, now])
        reloadSteward()
        return stewardSkills.first { $0.slug == slug }?.id ?? 0
    }

    func deleteSkill(_ id: Int64) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.deleteSkill(id)); return
        }
        db.run("DELETE FROM steward_skills WHERE id=?", [id])
        reloadSteward()
    }

    func setSkillEnabled(_ id: Int64, _ on: Bool) {
        db.run("UPDATE steward_skills SET enabled=? WHERE id=?", [on ? 1 : 0, id])
        reloadSteward()
    }

    func markSkillUsed(_ id: Int64) {
        db.run("UPDATE steward_skills SET uses=uses+1 WHERE id=?", [id])
        reloadSteward()
    }

    // MARK: 总管事对话记录（切页面 / 重启不丢）

    func loadChat(session: Int64) -> [(role: String, text: String, actionsJSON: String)] {
        db.query("SELECT role, text, actions FROM steward_chat WHERE session_id=? ORDER BY id ASC", [session]).map {
            (role: $0["role"] ?? "", text: $0["text"] ?? "", actionsJSON: $0["actions"] ?? "")
        }
    }

    /// 全量重写某个会话的对话记录（条数少，简单可靠）
    func saveChat(session: Int64, items: [(role: String, text: String, actionsJSON: String)]) {
        db.run("DELETE FROM steward_chat WHERE session_id=?", [session])
        let now = DateUtil.now()
        for it in items {
            db.run("INSERT INTO steward_chat(role,text,actions,session_id,created_at) VALUES(?,?,?,?,?)",
                   [it.role, it.text, it.actionsJSON, session, now])
        }
    }

    /// 追加一条对话记录（不动既有历史）。飞书通道等多轮追加场景用——
    /// saveChat 是全量重写语义，传单条 item 会把整个会话清空只剩这一条（历史 bug）
    func appendChat(session: Int64, role: String, text: String, actionsJSON: String = "") {
        db.run("INSERT INTO steward_chat(role,text,actions,session_id,created_at) VALUES(?,?,?,?,?)",
               [role, text, actionsJSON, session, DateUtil.now()])
    }

    func clearChat(session: Int64) {
        db.run("DELETE FROM steward_chat WHERE session_id=?", [session])
    }

    // MARK: 会话列表（首页 AI 助手侧栏）

    /// 把存量聊天归档进会话：老库 steward_chat 全在 session_id=0，首启时并入现有会话或包成「历史对话」
    func ensureChatSession() {
        reloadChatSessions()
        // 只归档尚未归属会话的旧记录（session_id=0），避免每次启动重复建会话
        let legacy = Int(db.query("SELECT COUNT(*) AS c FROM steward_chat WHERE session_id=0").first?["c"] ?? "0") ?? 0
        if legacy > 0 {
            let target = chatSessions.last?.id ?? createChatSession(title: "历史对话")
            db.run("UPDATE steward_chat SET session_id=? WHERE session_id=0", [target])
            reloadChatSessions()
        }
        if chatSessions.isEmpty {
            _ = createChatSession(title: "新的对话")
        }
        let saved = db.metaGet(activeChatMetaKey).flatMap { Int64($0) }
            ?? (currentOrgId == personalOrgId ? db.metaGet("chief_active_session").flatMap { Int64($0) } : nil) ?? 0
        if chatSessions.contains(where: { $0.id == saved }) {
            setActiveChatId(saved)
        } else {
            setActiveChatId(chatSessions.first?.id ?? 0)
            db.metaSet(activeChatMetaKey, String(activeChatId))
        }
    }

    func reloadChatSessions() {
        chatSessions = db.query("SELECT * FROM chat_sessions WHERE org_id=\(currentOrgId) ORDER BY updated_at DESC").map {
            ChatSession(id: Int64($0["id"] ?? "0") ?? 0, title: $0["title"] ?? "",
                        updatedAt: $0["updated_at"] ?? "",
                        source: ($0["source"] ?? "").isEmpty ? "local" : ($0["source"] ?? "local"))
        }
    }

    /// 新建会话；source 记来源渠道（local / feishu），侧栏据此显示渠道徽标
    @discardableResult
    func createChatSession(title: String, source: String = "local") -> Int64 {
        let now = DateUtil.now()
        db.run("INSERT INTO chat_sessions(title,created_at,updated_at,source,org_id) VALUES(?,?,?,?,?)",
               [title, now, now, source, currentOrgId])
        let id = db.query("SELECT last_insert_rowid() AS id").first.flatMap { Int64($0["id"] ?? "0") } ?? 0
        reloadChatSessions()
        return id
    }

    /// 渠道会话探测：飞书等外部通道按 chatId 映射到同一个会话时，先确认这个会话还活着
    func chatSession(_ id: Int64) -> ChatSession? {
        chatSessions.first { $0.id == id }
    }

    func renameChatSession(_ id: Int64, title: String) {
        db.run("UPDATE chat_sessions SET title=?, updated_at=? WHERE id=?", [title, DateUtil.now(), id])
        reloadChatSessions()
    }

    func deleteChatSession(_ id: Int64) {
        db.run("DELETE FROM steward_chat WHERE session_id=?", [id])
        db.run("DELETE FROM chat_sessions WHERE id=?", [id])
        if activeChatId == id {
            setActiveChatId(chatSessions.first(where: { $0.id != id })?.id ?? createChatSession(title: "新的对话"))
            db.metaSet(activeChatMetaKey, String(activeChatId))
        }
        reloadChatSessions()
    }

    func setActiveChatSession(_ id: Int64) {
        setActiveChatId(id)
        db.metaSet(activeChatMetaKey, String(id))
    }

    /// 有新消息就刷新排序时间；传 title 则同时改标题（首条消息自动命名）
    func touchChatSession(_ id: Int64, title: String? = nil) {
        if let title {
            db.run("UPDATE chat_sessions SET title=?, updated_at=? WHERE id=?", [title, DateUtil.now(), id])
        } else {
            db.run("UPDATE chat_sessions SET updated_at=? WHERE id=?", [DateUtil.now(), id])
        }
        reloadChatSessions()
    }

    /// 搜索：标题或消息正文全文匹配
    func searchChatSessions(_ q: String) -> [ChatSession] {
        let like = "%\(q)%"
        return db.query("""
            SELECT DISTINCT s.id, s.title, s.updated_at FROM chat_sessions s
            LEFT JOIN steward_chat c ON c.session_id = s.id
            WHERE s.org_id=? AND (s.title LIKE ? OR c.text LIKE ?)
            ORDER BY s.updated_at DESC
            """, [currentOrgId, like, like]).map {
            ChatSession(id: Int64($0["id"] ?? "0") ?? 0, title: $0["title"] ?? "", updatedAt: $0["updated_at"] ?? "")
        }
    }

    // ai runs

    /// 只刷新运行记录（每轮对话都会写一条，别为它触发全库 reload）
    func reloadAIRuns() {
        aiRuns = db.query("SELECT * FROM ai_runs WHERE org_id=\(currentOrgId) ORDER BY id DESC LIMIT 50").map { r in
            AIRun(id: Int64(r["id"] ?? "0") ?? 0, agentId: Int64(r["agent_id"] ?? "0") ?? 0,
                  agentName: r["agent_name"] ?? "", model: r["model"] ?? "", input: r["input"] ?? "",
                  output: r["output"] ?? "", tokens: Int(r["tokens"] ?? "0") ?? 0,
                  duration: Double(r["duration"] ?? "0") ?? 0, createdAt: r["created_at"] ?? "")
        }
    }

    func addRun(_ r: AIRun) {
        db.run("INSERT INTO ai_runs(agent_id,agent_name,model,input,output,tokens,duration,created_at,org_id) VALUES(?,?,?,?,?,?,?,?,?)",
               [r.agentId, r.agentName, r.model, r.input, r.output, r.tokens, r.duration, DateUtil.now(), currentOrgId])
        reloadAIRuns()
    }
}

// 行 → 模型：单独抽出来，避免一个超长初始化表达式把类型检查拖死
extension Store {
    fileprivate func mapSkillRow(_ r: [String: String]) -> StewardSkill {
        var s = StewardSkill()
        s.id = Int64(r["id"] ?? "0") ?? 0
        s.slug = r["slug"] ?? ""
        s.name = r["name"] ?? ""
        s.summary = r["summary"] ?? ""
        s.whenToUse = r["when_to_use"] ?? ""
        s.steps = r["steps"] ?? ""
        s.source = r["source"] ?? "auto"
        s.enabled = Int(r["enabled"] ?? "1") ?? 1
        s.uses = Int(r["uses"] ?? "0") ?? 0
        s.createdAt = r["created_at"] ?? ""
        s.updatedAt = r["updated_at"] ?? ""
        s.scope = r["scope"] ?? "general"
        s.tools = r["tools"] ?? ""
        s.template = r["template"] ?? ""
        s.allowLocal = Int(r["allow_local"] ?? "0") ?? 0
        return s
    }
}
