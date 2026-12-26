// Store 类主体：所有页面共用的可观察数据源（@Published）与一次性的全量 reload。
//
// 各业务的增删改查按域放在 Store+Work / Talk / Recruit / Agent / Autopilot / Server.swift 里，
// 这里只保留状态声明、init 的刷新调度和 db 访问器 —— 这样改某个业务时只翻一个文件。
// 任何写操作最后都会调 reload() / reloadXxx() 触发 @Published 更新，UI 只读，不直接碰 DB。
//
import Foundation

final class Store: ObservableObject {
    /// 工作空间（个人 / 单位）：见 Store+Org.swift
    @Published var orgs: [OrgItem] = []
    @Published var currentOrgId: Int64 = 1
    @Published var projects: [Project] = []
    @Published var tasks: [TaskItem] = []
    @Published var members: [Member] = []
    @Published var reports: [ReportItem] = []
    @Published var meetings: [MeetingItem] = []
    @Published var events: [EventItem] = []
    @Published var talks: [TalkItem] = []
    @Published var candidates: [Candidate] = []
    @Published var candidateFiles: [CandidateFile] = []
    @Published var jobs: [JobItem] = []
    /// 简历 ↔ 岗位关联（candidateId → [jobId]）
    @Published var candidateJobMap: [Int64: [Int64]] = [:]
    @Published var candidateScreens: [CandidateScreen] = []
    /// 面试沟通记录（一问一答）
    @Published var interviewQAs: [InterviewQA] = []
    @Published var repos: [RepoItem] = []
    @Published var agents: [AgentItem] = []
    @Published var aiRuns: [AIRun] = []
    @Published var mailAccounts: [MailAccount] = []
    @Published var mails: [MailItem] = []
    @Published var mailDrafts: [MailDraft] = []
    @Published var mailLogs: [MailLog] = []
    @Published var mailOutbox: [MailOutbox] = []
    @Published var servers: [ServerItem] = []
    @Published var serverCommands: [ServerCommand] = []
    @Published var schedules: [ScheduleItem] = []
    @Published var stewardDocs: [String: String] = [:]
    @Published var stewardMemories: [StewardMemory] = []
    @Published var stewardSkills: [StewardSkill] = []
    @Published var chatSessions: [ChatSession] = []
    /// 本地能力执行审计（终端/Python/文件/网页），最近 100 条，设置页展示
    @Published var localExecLogs: [LocalExecLog] = []
    /// 邮件值守（v2.0）：运行汇总与「邮件 → 行动项」明细
    @Published var autopilotRuns: [AutopilotRun] = []
    @Published var autopilotItems: [AutopilotItem] = []
    /// 当前活跃会话（重启后从 meta 恢复）
    private(set) var activeChatId: Int64 = 0

    /// 各业务 extension 在别的文件里，都要用同一个连接；这里只暴露访问器，
    /// 不暴露可写状态（db 本身不可替换），去掉 private 不改变封装边界。
    var db: DB { DB.shared }

    init() {
        // 先定空间再加载数据：所有 reload 都按 currentOrgId 过滤
        reloadOrgs()
        currentOrgId = resolveInitialOrg()
        installRemoteObserver()
        reload(); reloadMail(); reloadServers(); reloadSchedules(); reloadSteward(); reloadAutopilot()
        reloadLocalExecLogs(); ensureOrgDocs(); ensureChatSession()
    }

    /// 仅供 Store 内部跨文件写 activeChatId（会话管理在 Store+Agent.swift）。
    /// 保留 private(set) 语义：外部改活跃会话仍只能走 setActiveChatSession(_:)。
    func setActiveChatId(_ id: Int64) { activeChatId = id }

    func reload() {
        // 在线数据源：业务列表只来自服务端快照；没有快照时列表为空，不回退本地 SQLite
        if applyRemoteSnapshotIfOnline() {
            reloadAIRuns()
            objectWillChange.send()
            return
        }
        projects = db.query("SELECT * FROM projects WHERE org_id=\(currentOrgId) ORDER BY updated_at DESC").map { r in
            Project(id: Int64(r["id"] ?? "0") ?? 0, name: r["name"] ?? "", summary: r["summary"] ?? "",
                    status: r["status"] ?? "", owner: r["owner"] ?? "", progress: Int(r["progress"] ?? "0") ?? 0,
                    startDate: r["start_date"] ?? "", dueDate: r["due_date"] ?? "", risk: r["risk"] ?? "",
                    repoIds: r["repo_ids"] ?? "",
                    createdAt: r["created_at"] ?? "", updatedAt: r["updated_at"] ?? "")
        }
        tasks = db.query("SELECT * FROM tasks WHERE org_id=\(currentOrgId) ORDER BY CASE status WHEN '进行中' THEN 0 WHEN '待办' THEN 1 WHEN '待评审' THEN 2 WHEN '延后处理' THEN 3 WHEN '已完成' THEN 4 ELSE 5 END, sort, id").map { r in
            TaskItem(id: Int64(r["id"] ?? "0") ?? 0, projectId: Int64(r["project_id"] ?? "0") ?? 0,
                     title: r["title"] ?? "", detail: r["detail"] ?? "", assignee: r["assignee"] ?? "",
                     status: r["status"] ?? "", priority: r["priority"] ?? "", dueDate: r["due_date"] ?? "",
                     sort: Int(r["sort"] ?? "0") ?? 0,
                     createdAt: r["created_at"] ?? "", updatedAt: r["updated_at"] ?? "")
        }
        members = db.query("SELECT * FROM members WHERE org_id=\(currentOrgId) ORDER BY id").map { r in
            Member(id: Int64(r["id"] ?? "0") ?? 0, name: r["name"] ?? "", role: r["role"] ?? "",
                   email: r["email"] ?? "", status: r["status"] ?? "", load: Int(r["load"] ?? "0") ?? 0,
                   note: r["note"] ?? "", createdAt: r["created_at"] ?? "")
        }
        reports = db.query("SELECT * FROM reports WHERE org_id=\(currentOrgId) ORDER BY report_date DESC, id DESC").map { r in
            ReportItem(id: Int64(r["id"] ?? "0") ?? 0, memberId: Int64(r["member_id"] ?? "0") ?? 0,
                       kind: r["kind"] ?? "", title: r["title"] ?? "", content: r["content"] ?? "",
                       reportDate: r["report_date"] ?? "", createdAt: r["created_at"] ?? "")
        }
        meetings = db.query("SELECT * FROM meetings WHERE org_id=\(currentOrgId) ORDER BY meet_date DESC").map { r in
            MeetingItem(id: Int64(r["id"] ?? "0") ?? 0, title: r["title"] ?? "", meetDate: r["meet_date"] ?? "",
                        attendees: r["attendees"] ?? "", minutes: r["minutes"] ?? "", createdAt: r["created_at"] ?? "")
        }
        events = db.query("SELECT * FROM events WHERE org_id=\(currentOrgId) ORDER BY start_at").map { r in
            EventItem(id: Int64(r["id"] ?? "0") ?? 0, title: r["title"] ?? "", startAt: r["start_at"] ?? "",
                      endAt: r["end_at"] ?? "", type: r["type"] ?? "", place: r["place"] ?? "",
                      note: r["note"] ?? "", createdAt: r["created_at"] ?? "")
        }
        talks = db.query("SELECT * FROM talks WHERE org_id=\(currentOrgId) ORDER BY talk_date DESC, id DESC").map { r in
            TalkItem(id: Int64(r["id"] ?? "0") ?? 0, memberId: Int64(r["member_id"] ?? "0") ?? 0,
                     talkDate: r["talk_date"] ?? "", place: r["place"] ?? "", category: r["category"] ?? "工作状态",
                     mood: r["mood"] ?? "平稳", participants: r["participants"] ?? "",
                     summary: r["summary"] ?? "", advice: r["advice"] ?? "",
                     goal: r["goal"] ?? "", plan: r["plan"] ?? "", points: r["points"] ?? "",
                     result: r["result"] ?? "",
                     status: (r["status"] ?? "").isEmpty ? "已沟通" : (r["status"] ?? "已沟通"),
                     createdAt: r["created_at"] ?? "")
        }
        candidates = db.query("SELECT * FROM candidates WHERE org_id=\(currentOrgId) ORDER BY CASE status WHEN '待筛选' THEN 0 WHEN '已面试' THEN 1 WHEN '合格' THEN 2 WHEN '录取' THEN 3 WHEN '备用' THEN 4 ELSE 5 END, updated_at DESC, id DESC").map { r in
            Candidate(id: Int64(r["id"] ?? "0") ?? 0, name: r["name"] ?? "", position: r["position"] ?? "",
                      phone: r["phone"] ?? "", email: r["email"] ?? "", source: r["source"] ?? "",
                      status: r["status"] ?? "待筛选", years: r["years"] ?? "", expect: r["expect"] ?? "",
                      rating: Int(r["rating"] ?? "0") ?? 0, tags: r["tags"] ?? "",
                      resumeText: r["resume_text"] ?? "", note: r["note"] ?? "",
                      aiReport: r["ai_report"] ?? "",
                      interviewAt: r["interview_at"] ?? "",
                      createdAt: r["created_at"] ?? "", updatedAt: r["updated_at"] ?? "")
        }
        candidateFiles = db.query("SELECT * FROM candidate_files WHERE candidate_id IN (SELECT id FROM candidates WHERE org_id=\(currentOrgId)) ORDER BY id DESC").map { r in
            CandidateFile(id: Int64(r["id"] ?? "0") ?? 0, candidateId: Int64(r["candidate_id"] ?? "0") ?? 0,
                          fileName: r["file_name"] ?? "", relPath: r["rel_path"] ?? "", kind: r["kind"] ?? "",
                          size: Int64(r["size"] ?? "0") ?? 0, createdAt: r["created_at"] ?? "")
        }
        jobs = db.query("SELECT * FROM jobs WHERE org_id=\(currentOrgId) ORDER BY CASE status WHEN '招聘中' THEN 0 WHEN '已暂停' THEN 1 ELSE 2 END, updated_at DESC, id DESC").map { r in
            JobItem(id: Int64(r["id"] ?? "0") ?? 0, title: r["title"] ?? "", dept: r["dept"] ?? "",
                    level: r["level"] ?? "", headcount: Int(r["headcount"] ?? "1") ?? 1,
                    location: r["location"] ?? "", salary: r["salary"] ?? "",
                    status: r["status"] ?? "招聘中", jd: r["jd"] ?? "",
                    createdAt: r["created_at"] ?? "", updatedAt: r["updated_at"] ?? "")
        }
        candidateScreens = db.query("SELECT * FROM candidate_screens WHERE candidate_id IN (SELECT id FROM candidates WHERE org_id=\(currentOrgId)) ORDER BY updated_at DESC").map { r in
            CandidateScreen(id: Int64(r["id"] ?? "0") ?? 0,
                            candidateId: Int64(r["candidate_id"] ?? "0") ?? 0,
                            jobId: Int64(r["job_id"] ?? "0") ?? 0,
                            report: r["report"] ?? "", score: Int(r["score"] ?? "0") ?? 0,
                            verdict: r["verdict"] ?? "",
                            interviewReport: r["interview_report"] ?? "",
                            updatedAt: r["updated_at"] ?? "")
        }
        interviewQAs = db.query("SELECT * FROM candidate_interview_qa WHERE candidate_id IN (SELECT id FROM candidates WHERE org_id=\(currentOrgId)) ORDER BY sort, id").map { r in
            InterviewQA(id: Int64(r["id"] ?? "0") ?? 0,
                        candidateId: Int64(r["candidate_id"] ?? "0") ?? 0,
                        jobId: Int64(r["job_id"] ?? "0") ?? 0,
                        question: r["question"] ?? "", answer: r["answer"] ?? "",
                        hint: r["hint"] ?? "", sort: Int(r["sort"] ?? "0") ?? 0,
                        updatedAt: r["updated_at"] ?? "")
        }
        var jobMap: [Int64: [Int64]] = [:]
        for r in db.query("SELECT candidate_id, job_id FROM candidate_jobs WHERE candidate_id IN (SELECT id FROM candidates WHERE org_id=\(currentOrgId)) ORDER BY job_id") {
            let cid = Int64(r["candidate_id"] ?? "0") ?? 0
            let jid = Int64(r["job_id"] ?? "0") ?? 0
            if cid > 0, jid > 0 { jobMap[cid, default: []].append(jid) }
        }
        candidateJobMap = jobMap
        repos = db.query("SELECT * FROM repos WHERE org_id=\(currentOrgId) ORDER BY id").map { r in
            RepoItem(id: Int64(r["id"] ?? "0") ?? 0, name: r["name"] ?? "", localPath: r["local_path"] ?? "",
                     baseUrl: r["base_url"] ?? "",
                     owner: r["owner"] ?? "", repoName: r["repo_name"] ?? "", authType: r["auth_type"] ?? "token",
                     token: SecretVault.open(r["token"] ?? ""), username: r["username"] ?? "",
                     password: SecretVault.open(r["password"] ?? ""),
                     defaultBranch: r["default_branch"] ?? "", enabled: Int(r["enabled"] ?? "1") ?? 1,
                     lastSync: r["last_sync"] ?? "", lastError: r["last_error"] ?? "",
                     createdAt: r["created_at"] ?? "")
        }
        agents = db.query("SELECT * FROM agents ORDER BY sort, id").map { r in
            AgentItem(id: Int64(r["id"] ?? "0") ?? 0, name: r["name"] ?? "", slug: r["slug"] ?? "",
                      icon: r["icon"] ?? "cpu", category: r["category"] ?? "",
                      enabled: Int(r["enabled"] ?? "1") ?? 1, model: r["model"] ?? "",
                      prompt: r["prompt"] ?? "", template: r["template"] ?? "",
                      builtin: Int(r["builtin"] ?? "0") ?? 0, sort: Int(r["sort"] ?? "0") ?? 0,
                      createdAt: r["created_at"] ?? "", updatedAt: r["updated_at"] ?? "",
                      module: (r["module"] ?? "office").isEmpty ? "office" : (r["module"] ?? "office"),
                      hint: r["hint"] ?? "", commands: r["commands"] ?? "",
                      migrated: Int(r["migrated"] ?? "0") ?? 0)
        }
        // 运行记录只刷自己：每轮对话都会 addRun，没必要为它重载全库（项目/邮件/服务器……）
        reloadAIRuns()
        objectWillChange.send()
    }
}
