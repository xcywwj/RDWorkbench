import Foundation

// Store 的工作空间（个人 / 单位）管理：当前空间、切换、新建、改名、归档。
//
// 隔离方式：业务表都有 org_id；reload / reloadXxx 的查询统一带 `WHERE org_id=当前空间`。
// 切空间只改 meta + 重载列表，不复制、不移动任何数据；归档只是把空间从菜单里隐藏。
// 邮箱与邮件值守不参与隔离（用户明确要求邮箱共享），所以切空间不碰 mail_*、autopilot_*。
//
// 维护注意：
//   · 新建业务数据时由各 saveXxx 把 org_id 写成当前空间；改这条约定等于破坏隔离；
//   · 「个人」空间不允许归档，避免把自己锁在空空间里；
//   · 切换后广播 .wbOrgChanged，页面可据此清理临时选中态。

extension Store {

    // MARK: 当前空间

    var personalOrgId: Int64 {
        orgs.first(where: { $0.isPersonal })?.id ?? orgs.first?.id ?? 1
    }

    var currentOrg: OrgItem? {
        orgs.first(where: { $0.id == currentOrgId })
    }

    var currentOrgName: String {
        currentOrg?.name ?? "个人"
    }

    /// 当前空间的活跃会话 meta key（每个空间各自记得自己聊到哪）
    var activeChatMetaKey: String { "chief_active_session_\(currentOrgId)" }

    /// 启动时确定当前空间：meta 里的值必须仍然存在且启用，否则退回「个人」
    func resolveInitialOrg() -> Int64 {
        let saved = Int64(DB.shared.metaGet("current_org_id") ?? "") ?? 0
        if orgs.contains(where: { $0.id == saved && $0.enabled == 1 }) { return saved }
        let fallback = orgs.first(where: { $0.isPersonal && $0.enabled == 1 })?.id
            ?? orgs.first(where: { $0.enabled == 1 })?.id ?? 1
        DB.shared.metaSet("current_org_id", String(fallback))
        return fallback
    }

    func reloadOrgs() {
        orgs = DB.shared.query("SELECT * FROM orgs ORDER BY sort, id").map { r in
            OrgItem(id: Int64(r["id"] ?? "0") ?? 0,
                    name: r["name"] ?? "",
                    kind: (r["kind"] ?? "").isEmpty ? "company" : (r["kind"] ?? "company"),
                    note: r["note"] ?? "",
                    sort: Int(r["sort"] ?? "0") ?? 0,
                    enabled: Int(r["enabled"] ?? "1") ?? 1,
                    createdAt: r["created_at"] ?? "")
        }
    }

    /// 切换空间：改 meta → 重载所有按空间隔离的数据 → 保证该空间的 AI 人设文档与会话存在
    func switchOrg(_ id: Int64) {
        guard id != currentOrgId,
              orgs.contains(where: { $0.id == id && $0.enabled == 1 }) else { return }
        currentOrgId = id
        DB.shared.metaSet("current_org_id", String(id))
        reload()
        reloadServers()
        reloadSteward()
        reloadAIRuns()
        ensureOrgDocs()
        ensureChatSession()
        objectWillChange.send()
        NotificationCenter.default.post(name: .wbOrgChanged, object: nil)
    }

    // MARK: 空间管理

    @discardableResult
    func saveOrg(name: String, kind: String, note: String = "") -> Int64 {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let nextSort = (DB.shared.query("SELECT COALESCE(MAX(sort), -1) AS m FROM orgs").first?["m"] ?? "0").flatMap { Int($0) } ?? 0
        DB.shared.run("INSERT INTO orgs(name,kind,note,sort,enabled,created_at) VALUES(?,?,?,?,1,?)",
                      [trimmed, kind, note, nextSort + 1, DateUtil.now()])
        let id = Int64(DB.shared.query("SELECT last_insert_rowid() AS id").first?["id"] ?? "0") ?? 0
        reloadOrgs()
        objectWillChange.send()
        return id
    }

    func renameOrg(_ id: Int64, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DB.shared.run("UPDATE orgs SET name=? WHERE id=?", [trimmed, id])
        reloadOrgs()
        objectWillChange.send()
    }

    func setOrgNote(_ id: Int64, note: String) {
        DB.shared.run("UPDATE orgs SET note=? WHERE id=?", [note, id])
        reloadOrgs()
    }

    /// 归档 / 恢复：只隐藏菜单项，不删任何业务数据（删除空间不在本期范围，避免误删）
    func setOrgEnabled(_ id: Int64, _ on: Bool) {
        guard id != personalOrgId else { return }
        DB.shared.run("UPDATE orgs SET enabled=? WHERE id=?", [on ? 1 : 0, id])
        reloadOrgs()
        objectWillChange.send()
    }

    /// 空间下的数据量（管理面板展示；切走前先看有多少数据）
    func orgDataCounts(_ id: Int64) -> (projects: Int, tasks: Int, repos: Int, servers: Int, reports: Int) {
        func count(_ table: String) -> Int {
            Int(DB.shared.query("SELECT COUNT(*) AS c FROM \(table) WHERE org_id=?", [id]).first?["c"] ?? "0") ?? 0
        }
        return (count("projects"), count("tasks"), count("repos"), count("servers"), count("reports"))
    }

    // MARK: AI 人设文档（按空间独立）

    /// 库里的人设文档按空间前缀存；个人空间兼容旧的裸 key（老库不用迁移也能读）
    func docKey(_ key: String) -> String { "\(currentOrgId):\(key)" }

    /// 新空间第一次进入时把人设/画像/长期记忆的默认文案种进去，避免 AI 一片空白
    func ensureOrgDocs() {
        let defaults: [(String, String)] = [
            ("soul", StewardDocs.defaultSoul),
            ("user", StewardDocs.defaultUser),
            ("memory", StewardDocs.defaultMemory)
        ]
        var changed = false
        for (key, value) in defaults where doc(key).isEmpty {
            DB.shared.run("""
                INSERT INTO steward_docs(key,content,updated_at) VALUES(?,?,?)
                ON CONFLICT(key) DO UPDATE SET content=excluded.content, updated_at=excluded.updated_at
                """, [docKey(key), value, DateUtil.now()])
            changed = true
        }
        if changed { reloadSteward() }
    }
}
