// 建表与迁移：migrate() 负责首次建表 + 老库平滑补列，migrateMail() 负责邮件相关的列与索引。
//
// 全部用 CREATE TABLE IF NOT EXISTS / ALTER TABLE ADD COLUMN 这种可重复执行的方式，
// 每次启动都跑一遍也不会坏 —— 这是本工程唯一的迁移机制，没有版本号表，也不回滚。
// 加字段时只追加、不改名不删列：老库升级全靠这一步，删列等于丢用户数据。
//
import Foundation

extension DB {

    // MARK: - 表结构

    /// 由 DB.init 调用：拆分到本文件后必须 internal，否则 Database.swift 里看不见。
    func migrate() {
        exec("""
        CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE IF NOT EXISTS orgs (
            id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, kind TEXT DEFAULT 'company',
            note TEXT DEFAULT '', sort INTEGER DEFAULT 0, enabled INTEGER DEFAULT 1, created_at TEXT);
        CREATE TABLE IF NOT EXISTS members (
            id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, role TEXT, email TEXT,
            status TEXT DEFAULT '在岗', load INTEGER DEFAULT 0, note TEXT, created_at TEXT);
        CREATE TABLE IF NOT EXISTS projects (
            id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, summary TEXT, status TEXT,
            owner TEXT, progress INTEGER DEFAULT 0, start_date TEXT, due_date TEXT, risk TEXT,
            created_at TEXT, updated_at TEXT);
        CREATE TABLE IF NOT EXISTS tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT, project_id INTEGER DEFAULT 0, title TEXT NOT NULL,
            detail TEXT, assignee TEXT, status TEXT, priority TEXT, due_date TEXT,
            created_at TEXT, updated_at TEXT, sort INTEGER DEFAULT 0);
        CREATE TABLE IF NOT EXISTS reports (
            id INTEGER PRIMARY KEY AUTOINCREMENT, member_id INTEGER DEFAULT 0, kind TEXT, title TEXT,
            content TEXT, report_date TEXT, created_at TEXT);
        CREATE TABLE IF NOT EXISTS meetings (
            id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT, meet_date TEXT, attendees TEXT,
            minutes TEXT, created_at TEXT);
        CREATE TABLE IF NOT EXISTS events (
            id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT, start_at TEXT, end_at TEXT,
            type TEXT, place TEXT, note TEXT, created_at TEXT);
        CREATE TABLE IF NOT EXISTS talks (
            id INTEGER PRIMARY KEY AUTOINCREMENT, member_id INTEGER DEFAULT 0, talk_date TEXT,
            place TEXT, category TEXT, mood TEXT, participants TEXT, summary TEXT, advice TEXT,
            goal TEXT DEFAULT '', plan TEXT DEFAULT '', points TEXT DEFAULT '', result TEXT DEFAULT '',
            status TEXT DEFAULT '已沟通',
            created_at TEXT);        CREATE TABLE IF NOT EXISTS candidates (
            id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, position TEXT, phone TEXT, email TEXT,
            source TEXT, status TEXT, years TEXT, expect TEXT, rating INTEGER DEFAULT 0, tags TEXT,
            resume_text TEXT, note TEXT, ai_report TEXT, interview_at TEXT, created_at TEXT, updated_at TEXT);
        CREATE TABLE IF NOT EXISTS candidate_files (
            id INTEGER PRIMARY KEY AUTOINCREMENT, candidate_id INTEGER, file_name TEXT, rel_path TEXT,
            kind TEXT, size INTEGER DEFAULT 0, created_at TEXT);
        CREATE TABLE IF NOT EXISTS jobs (
            id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT, dept TEXT, level TEXT,
            headcount INTEGER DEFAULT 1, location TEXT, salary TEXT, status TEXT DEFAULT '招聘中',
            jd TEXT, created_at TEXT, updated_at TEXT);
        CREATE TABLE IF NOT EXISTS candidate_jobs (
            candidate_id INTEGER, job_id INTEGER, created_at TEXT,
            PRIMARY KEY(candidate_id, job_id));
        CREATE TABLE IF NOT EXISTS candidate_screens (
            id INTEGER PRIMARY KEY AUTOINCREMENT, candidate_id INTEGER, job_id INTEGER,
            report TEXT, score INTEGER DEFAULT 0, verdict TEXT, updated_at TEXT,
            UNIQUE(candidate_id, job_id));
        CREATE TABLE IF NOT EXISTS candidate_interview_qa (
            id INTEGER PRIMARY KEY AUTOINCREMENT, candidate_id INTEGER, job_id INTEGER,
            question TEXT, answer TEXT, hint TEXT, sort INTEGER DEFAULT 0,
            created_at TEXT, updated_at TEXT);
        CREATE TABLE IF NOT EXISTS repos (
            id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, local_path TEXT DEFAULT '',
            base_url TEXT, owner TEXT, repo_name TEXT,
            auth_type TEXT, token TEXT, username TEXT, password TEXT, default_branch TEXT,
            enabled INTEGER DEFAULT 1, last_sync TEXT, last_error TEXT, created_at TEXT);
        CREATE TABLE IF NOT EXISTS repo_cache (
            repo_id INTEGER, kind TEXT, payload TEXT, updated_at TEXT,
            PRIMARY KEY(repo_id, kind));
        CREATE TABLE IF NOT EXISTS agents (
            id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, slug TEXT, icon TEXT, category TEXT,
            enabled INTEGER DEFAULT 1, model TEXT, prompt TEXT, template TEXT, builtin INTEGER DEFAULT 0,
            sort INTEGER DEFAULT 0, created_at TEXT, updated_at TEXT,
            module TEXT DEFAULT 'office', hint TEXT DEFAULT '', commands TEXT DEFAULT '');
        CREATE TABLE IF NOT EXISTS ai_runs (
            id INTEGER PRIMARY KEY AUTOINCREMENT, agent_id INTEGER, agent_name TEXT, model TEXT,
            input TEXT, output TEXT, tokens INTEGER DEFAULT 0, duration REAL DEFAULT 0, created_at TEXT);
        CREATE TABLE IF NOT EXISTS mail_accounts (
            id INTEGER PRIMARY KEY AUTOINCREMENT, provider TEXT, address TEXT, display_name TEXT,
            enabled INTEGER DEFAULT 1, created_at TEXT);
        CREATE TABLE IF NOT EXISTS mails (
            id INTEGER PRIMARY KEY AUTOINCREMENT, account_id INTEGER DEFAULT 0, subject TEXT,
            from_name TEXT, from_addr TEXT, to_addrs TEXT, mail_date TEXT, body TEXT,
            folder TEXT DEFAULT '收件箱', is_read INTEGER DEFAULT 0, is_starred INTEGER DEFAULT 0,
            label TEXT, created_at TEXT);
        CREATE TABLE IF NOT EXISTS mail_drafts (
            id INTEGER PRIMARY KEY AUTOINCREMENT, account_id INTEGER DEFAULT 0, to_addr TEXT,
            subject TEXT, body TEXT, tone TEXT, status TEXT DEFAULT '草稿', created_at TEXT);
        CREATE TABLE IF NOT EXISTS mail_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT, slug TEXT, title TEXT, detail TEXT, created_at TEXT);
        CREATE TABLE IF NOT EXISTS mail_outbox (
            id INTEGER PRIMARY KEY AUTOINCREMENT, draft_id INTEGER DEFAULT 0, to_addr TEXT,
            subject TEXT, body TEXT, send_at TEXT, status TEXT DEFAULT '待发送', created_at TEXT);
        CREATE TABLE IF NOT EXISTS servers (
            id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, host TEXT NOT NULL,
            port INTEGER DEFAULT 22, user TEXT DEFAULT 'root', password TEXT, identity TEXT,
            group_name TEXT, tags TEXT, note TEXT, status TEXT DEFAULT '未测试', last_check TEXT,
            created_at TEXT);
        CREATE TABLE IF NOT EXISTS server_commands (
            id INTEGER PRIMARY KEY AUTOINCREMENT, server_id INTEGER DEFAULT 0, server_name TEXT,
            command TEXT, output TEXT, exit_code INTEGER DEFAULT 0, duration REAL DEFAULT 0,
            source TEXT DEFAULT 'manual', created_at TEXT);
        CREATE TABLE IF NOT EXISTS schedules (
            id INTEGER PRIMARY KEY AUTOINCREMENT, slug TEXT UNIQUE, name TEXT, detail TEXT,
            icon TEXT DEFAULT 'timer', interval_minutes INTEGER DEFAULT 30, enabled INTEGER DEFAULT 1,
            last_run TEXT, last_result TEXT, created_at TEXT);
        CREATE TABLE IF NOT EXISTS steward_docs (
            key TEXT PRIMARY KEY, content TEXT, updated_at TEXT);
        CREATE TABLE IF NOT EXISTS steward_memories (
            id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT DEFAULT 'fact', content TEXT,
            source TEXT DEFAULT 'auto', created_at TEXT);
        CREATE TABLE IF NOT EXISTS steward_skills (
            id INTEGER PRIMARY KEY AUTOINCREMENT, slug TEXT UNIQUE, name TEXT, summary TEXT,
            when_to_use TEXT, steps TEXT, source TEXT DEFAULT 'auto', enabled INTEGER DEFAULT 1,
            uses INTEGER DEFAULT 0, scope TEXT DEFAULT 'general', tools TEXT DEFAULT '',
            template TEXT DEFAULT '', allow_local INTEGER DEFAULT 0, created_at TEXT, updated_at TEXT);
        CREATE TABLE IF NOT EXISTS steward_chat (
            id INTEGER PRIMARY KEY AUTOINCREMENT, role TEXT, text TEXT,
            actions TEXT DEFAULT '', created_at TEXT);
        CREATE TABLE IF NOT EXISTS chat_sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT,
            created_at TEXT, updated_at TEXT, source TEXT DEFAULT 'local');
        CREATE TABLE IF NOT EXISTS autopilot_runs (
            id INTEGER PRIMARY KEY AUTOINCREMENT, trigger TEXT, status TEXT DEFAULT 'running',
            scanned INTEGER DEFAULT 0, applied INTEGER DEFAULT 0, awaiting INTEGER DEFAULT 0,
            failed INTEGER DEFAULT 0, summary TEXT, started_at TEXT, finished_at TEXT);
        CREATE TABLE IF NOT EXISTS autopilot_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT, run_id INTEGER DEFAULT 0, mail_id INTEGER DEFAULT 0,
            mail_subject TEXT, mail_from TEXT, kind TEXT, title TEXT, payload TEXT DEFAULT "",
            tier TEXT DEFAULT 'confirm', status TEXT DEFAULT 'awaiting',
            receipt TEXT DEFAULT '', undo TEXT DEFAULT '', created_at TEXT, decided_at TEXT);
        CREATE TABLE IF NOT EXISTS local_exec_log (
            id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, target TEXT DEFAULT "",
            ok INTEGER DEFAULT 0, exit_code INTEGER DEFAULT 0, duration REAL DEFAULT 0,
            output_preview TEXT DEFAULT '', source TEXT DEFAULT '', created_at TEXT);
        """)
        // 会话化：旧库平滑补列（steward_chat 归属会话）
        exec("ALTER TABLE steward_chat ADD COLUMN session_id INTEGER DEFAULT 0")
        // 会话来源：local = 工作台里聊的，feishu = 飞书机器人通道进来的。
        // 侧栏要按来源显示渠道徽标（否则飞书会话和本地会话长得一样，用户会以为飞书对话没记录）。
        let sessionCols = Set(query("PRAGMA table_info(chat_sessions)").map { $0["name"] ?? "" })
        if !sessionCols.contains("source") { exec("ALTER TABLE chat_sessions ADD COLUMN source TEXT DEFAULT 'local'") }
        // 存量回填：老库的飞书会话没有来源标记，按 feishu_chat_map 补一次（只影响侧栏展示，不动消息）
        if let raw = query("SELECT value FROM meta WHERE key='feishu_chat_map'").first?["value"],
           let data = raw.data(using: .utf8),
           let map = try? JSONSerialization.jsonObject(with: data) as? [String: NSNumber] {
            let ids = map.values.map { String($0.int64Value) }.filter { $0 != "0" }
            if !ids.isEmpty {
                exec("UPDATE chat_sessions SET source='feishu' WHERE id IN (\(ids.joined(separator: ",")))")
            }
        }
        // 「个人 / 单位」多空间：业务表补 org_id（老数据统一归到 id=1 的个人空间）
        // 邮箱（mail_*）、邮件值守（autopilot_*）、技能库（steward_skills）、执行审计不参与隔离。
        let orgTables = ["projects", "tasks", "members", "reports", "meetings", "events", "talks",
                         "candidates", "jobs", "repos", "servers", "chat_sessions", "ai_runs",
                         "steward_memories"]
        for table in orgTables {
            let cols = Set(query("PRAGMA table_info(\(table))").map { $0["name"] ?? "" })
            if !cols.isEmpty, !cols.contains("org_id") {
                exec("ALTER TABLE \(table) ADD COLUMN org_id INTEGER DEFAULT 1")
            }
        }
        // 首次建库：至少有一个「个人」空间；当前空间指向它
        if (query("SELECT COUNT(*) AS c FROM orgs").first?["c"] ?? "0") == "0" {
            run("INSERT INTO orgs(name,kind,note,sort,enabled,created_at) VALUES('个人','personal','默认个人空间',0,1,?)",
                [DateUtil.now()])
        }
        if metaGet("current_org_id") == nil {
            metaSet("current_org_id", query("SELECT id FROM orgs ORDER BY sort, id LIMIT 1").first?["id"] ?? "1")
        }
        // 看板拖拽排序：旧库平滑补列
        exec("ALTER TABLE tasks ADD COLUMN sort INTEGER DEFAULT 0")
        run("UPDATE tasks SET sort = id WHERE sort = 0 OR sort IS NULL")
        // Git 审阅：老库平滑补「本机仓库目录」列（非空 = 本地仓库，走 /usr/bin/git 操作）
        let repoCols = Set(query("PRAGMA table_info(repos)").map { $0["name"] ?? "" })
        if !repoCols.contains("local_path") { exec("ALTER TABLE repos ADD COLUMN local_path TEXT DEFAULT ''") }
        // 运维中心：旧库平滑补密码列
        let serverCols = Set(query("PRAGMA table_info(servers)").map { $0["name"] ?? "" })
        if !serverCols.contains("password") { exec("ALTER TABLE servers ADD COLUMN password TEXT") }
        if !serverCols.contains("private_key") { exec("ALTER TABLE servers ADD COLUMN private_key TEXT") }
        // 技能库：旧库平滑补「执行语义」列（领域 / 动作白名单 / 绑定模板），已有技能自动变成可执行
        let skillCols = Set(query("PRAGMA table_info(steward_skills)").map { $0["name"] ?? "" })
        if !skillCols.contains("scope") { exec("ALTER TABLE steward_skills ADD COLUMN scope TEXT DEFAULT 'general'") }
        if !skillCols.contains("tools") { exec("ALTER TABLE steward_skills ADD COLUMN tools TEXT DEFAULT ''") }
        if !skillCols.contains("template") { exec("ALTER TABLE steward_skills ADD COLUMN template TEXT DEFAULT ''") }
        // 本机能力授权：技能要执行终端/Python/文件写入，必须单独勾选（默认 0）
        if !skillCols.contains("allow_local") { exec("ALTER TABLE steward_skills ADD COLUMN allow_local INTEGER DEFAULT 0") }
        // 运维中心：状态改成「最近一次手动连接的结果」，老库里的探针式取值平滑迁移
        exec("UPDATE servers SET status='可连接' WHERE status='运行中'")
        exec("UPDATE servers SET status='连接失败' WHERE status IN ('离线','告警')")
        exec("UPDATE servers SET status='未测试' WHERE status IS NULL OR status='未知' OR status=''")
        // 项目关联仓库：老库平滑补列
        let projectCols = Set(query("PRAGMA table_info(projects)").map { $0["name"] ?? "" })
        if !projectCols.contains("repo_ids") { exec("ALTER TABLE projects ADD COLUMN repo_ids TEXT DEFAULT ''") }
        // 简历管理：AI 初筛报告落库（老库平滑补列）
        let candCols = Set(query("PRAGMA table_info(candidates)").map { $0["name"] ?? "" })
        if !candCols.contains("ai_report") { exec("ALTER TABLE candidates ADD COLUMN ai_report TEXT DEFAULT ''") }
        // 面试复盘结论：初筛报告按 简历×岗位 存，面试后的再评估另存一列（不覆盖初筛）
        let screenCols = Set(query("PRAGMA table_info(candidate_screens)").map { $0["name"] ?? "" })
        if !screenCols.contains("interview_report") { exec("ALTER TABLE candidate_screens ADD COLUMN interview_report TEXT DEFAULT ''") }
        // 员工沟通：从「事后记录」升级为 沟通前准备 → 现场对照 → 谈完复盘
        let talkCols = Set(query("PRAGMA table_info(talks)").map { $0["name"] ?? "" })
        let talkNewCols: [(String, String)] = [
            ("goal", "TEXT DEFAULT ''"), ("plan", "TEXT DEFAULT ''"),
            ("points", "TEXT DEFAULT ''"), ("result", "TEXT DEFAULT ''"),
            ("status", "TEXT DEFAULT '已沟通'")
        ]
        for (name, type) in talkNewCols where !talkCols.contains(name) {
            exec("ALTER TABLE talks ADD COLUMN \(name) \(type)")
        }
        // 招聘岗位：把老库里的 candidates.position 文本升格为岗位实体，并建立关联（只做一次）
        if metaGet("jobs_migrated") == nil {
            let titles = Set(query("SELECT DISTINCT position FROM candidates WHERE position IS NOT NULL AND position <> ''")
                .compactMap { $0["position"] })
            for title in titles {
                let exist = query("SELECT id FROM jobs WHERE title=?", [title]).first?["id"] ?? ""
                var jobId = Int64(exist) ?? 0
                if jobId == 0 {
                    run("INSERT INTO jobs(title,dept,level,headcount,location,salary,status,jd,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?)",
                        [title, "", "", 1, "", "", "招聘中", "", DateUtil.now(), DateUtil.now()])
                    jobId = Int64(query("SELECT last_insert_rowid() AS id").first?["id"] ?? "0") ?? 0
                }
                if jobId > 0 {
                    run("INSERT OR IGNORE INTO candidate_jobs(candidate_id,job_id,created_at) SELECT id,?,? FROM candidates WHERE position=?", [jobId, DateUtil.now(), title])
                    // 老报告迁到对应岗位下
                    run("INSERT OR REPLACE INTO candidate_screens(candidate_id,job_id,report,score,verdict,updated_at) SELECT id,?,ai_report,0,'',? FROM candidates WHERE position=? AND ai_report IS NOT NULL AND ai_report <> ''",
                        [jobId, DateUtil.now(), title])
                }
            }
            metaSet("jobs_migrated", "1")
        }
        // Agent 归属模块：老库补列 + 按内置 slug 回填
        let agentCols = Set(query("PRAGMA table_info(agents)").map { $0["name"] ?? "" })
        if !agentCols.contains("module") { exec("ALTER TABLE agents ADD COLUMN module TEXT DEFAULT 'office'") }
        if !agentCols.contains("hint") { exec("ALTER TABLE agents ADD COLUMN hint TEXT DEFAULT ''") }
        if !agentCols.contains("commands") { exec("ALTER TABLE agents ADD COLUMN commands TEXT DEFAULT ''") }
        if !agentCols.contains("migrated") { exec("ALTER TABLE agents ADD COLUMN migrated INTEGER DEFAULT 0") }
        // 邮件 Agent 恢复成「可编辑的模块配置」：它们在邮箱页仍在用（MailAgentRunner 读 agents 行），
        // 之前被并进技能库后界面上就没了编辑入口。只改标记，不动任何提示词内容。
        exec("UPDATE agents SET migrated=0 WHERE module='mail'")
        exec("UPDATE agents SET module='mail' WHERE slug LIKE 'mail-%' AND (module IS NULL OR module='' OR module='office')")
        exec("UPDATE agents SET module='ops' WHERE slug LIKE 'ops-%' AND (module IS NULL OR module='' OR module='office')")
        migrateMail()
        // 简历姓名识别修复（v2）：旧口径把编号前缀 IY0101 的 IY、高级Java 的「高级」、
        // 「需有医学背景」这类说明当成了姓名。只修「明显不是人名」的旧值，手工改过的正常姓名不动。
        // 一次性执行：修完打 meta 标记，后续升级不再重复扫描。
        if metaGet("candidate_names_repaired_v3") == nil {
            let rows = query("SELECT id, name, resume_text FROM candidates")
            for r in rows {
                let id = r["id"] ?? "0"
                let current = r["name"] ?? ""
                let text = r["resume_text"] ?? ""
                let fileName = query("SELECT file_name FROM candidate_files WHERE candidate_id=? ORDER BY id LIMIT 1", [id])
                    .first?["file_name"] ?? ""
                guard ResumePosition.isSuspiciousName(current)
                        || ResumePosition.isCompanyLike(current, in: fileName) else { continue }
                var fixed = ResumePosition.nameFromContent(text) ?? ResumePosition.personName(fromFileName: fileName)
                if !ResumePosition.isPlausibleName(fixed) {
                    // 推荐报告把姓名隐去（姓 ___ 名： ***）时无真实姓名可用，用文件名编号区分档案
                    let code = ResumePosition.codeFromFileName(fileName)
                    fixed = code.isEmpty ? "未命名" : "未命名-\(code)"
                }
                guard fixed != current else { continue }
                run("UPDATE candidates SET name=? WHERE id=?", [fixed, id])
            }
            metaSet("candidate_names_repaired_v3", "1")
        }
    }

    /// 邮件账户配置列（IMAP/SMTP）：老库平滑补列，并给内置服务商补全默认主机
    private func migrateMail() {
        let accountCols = Set(query("PRAGMA table_info(mail_accounts)").map { $0["name"] ?? "" })
        let newCols: [(String, String)] = [
            ("imap_host", "TEXT"), ("imap_port", "INTEGER DEFAULT 993"), ("imap_tls", "INTEGER DEFAULT 1"),
            ("imap_user", "TEXT"), ("imap_pass", "TEXT"),
            ("smtp_host", "TEXT"), ("smtp_port", "INTEGER DEFAULT 465"), ("smtp_tls", "INTEGER DEFAULT 1"),
            ("smtp_user", "TEXT"), ("smtp_pass", "TEXT"),
            ("sync_limit", "INTEGER DEFAULT 200"), ("last_sync", "TEXT"), ("last_error", "TEXT"),
            ("last_uid", "TEXT DEFAULT ''")
        ]
        for (name, type) in newCols where !accountCols.contains(name) {
            exec("ALTER TABLE mail_accounts ADD COLUMN \(name) \(type)")
        }

        // 拉取条数：老库默认 20 太小，统一提到 200（用户手动调过更大值的不动）
        exec("UPDATE mail_accounts SET sync_limit=200 WHERE sync_limit IS NULL OR sync_limit<=20")

        let mailCols = Set(query("PRAGMA table_info(mails)").map { $0["name"] ?? "" })
        if !mailCols.contains("uid") { exec("ALTER TABLE mails ADD COLUMN uid TEXT DEFAULT ''") }
        if !mailCols.contains("html_body") { exec("ALTER TABLE mails ADD COLUMN html_body TEXT DEFAULT ''") }
        // 邮件值守（v2.0）：这封邮件被值守处理的时间（空 = 未处理）
        if !mailCols.contains("autopilot_at") { exec("ALTER TABLE mails ADD COLUMN autopilot_at TEXT DEFAULT ''") }
        exec("CREATE UNIQUE INDEX IF NOT EXISTS idx_mails_uid ON mails(account_id, uid) WHERE uid <> ''")

        let outboxCols = Set(query("PRAGMA table_info(mail_outbox)").map { $0["name"] ?? "" })
        if !outboxCols.contains("account_id") { exec("ALTER TABLE mail_outbox ADD COLUMN account_id INTEGER DEFAULT 0") }

        // 老库里的 QQ/163/126 占位账户：补上默认主机端口，用户只需填地址与授权码
        for p in MailPresets.all where p.provider != "自定义" {
            exec("UPDATE mail_accounts SET imap_host='\(p.imapHost)', imap_port=\(p.imapPort), smtp_host='\(p.smtpHost)', smtp_port=\(p.smtpPort) WHERE provider='\(p.provider)' AND (imap_host IS NULL OR imap_host='')")
        }
    }
}
