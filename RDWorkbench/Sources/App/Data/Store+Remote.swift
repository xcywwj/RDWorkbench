import Foundation

// Store 的远程数据源：业务数据只有在线服务端一份，用服务端快照覆盖 @Published 列表。
// 没有快照（未登录/首次同步前）时列表保持为空，不再回退到本地 SQLite。

extension Store {

    /// 返回 true 表示已用远程快照覆盖，调用方不要再查本地库。
    @discardableResult
    func applyRemoteSnapshotIfOnline() -> Bool {
        guard RemoteBridge.shared.mode == "online" else { return false }
        guard let snapshot = RemoteBridge.shared.snapshot else {
            // 还没有服务端快照（未登录或首次同步前）：业务列表保持为空，绝不回退读本地 SQLite 旧数据
            projects = []; tasks = []; members = []; reports = []; meetings = []
            events = []; talks = []; candidates = []; jobs = []
            mailAccounts = []; mails = []; mailDrafts = []; mailOutbox = []
            stewardSkills = []
            return true
        }

        projects = snapshot.projects.map {
            Project(id: $0.id, name: $0.name, summary: $0.summary ?? "",
                    status: $0.status ?? "进行中", owner: $0.owner ?? "",
                    progress: $0.progress ?? 0, startDate: $0.startDate ?? "",
                    dueDate: $0.dueDate ?? "", risk: $0.risk ?? "",
                    repoIds: $0.repoIds ?? "", createdAt: $0.createdAt ?? "",
                    updatedAt: $0.updatedAt ?? "")
        }
        tasks = snapshot.tasks.map {
            TaskItem(id: $0.id, projectId: $0.projectId ?? 0, title: $0.title,
                     detail: $0.detail ?? "", assignee: $0.assignee ?? "",
                     status: $0.status ?? "待办", priority: $0.priority ?? "中",
                     dueDate: $0.dueDate ?? "", sort: $0.sort ?? 0,
                     createdAt: $0.createdAt ?? "", updatedAt: $0.updatedAt ?? "")
        }
        members = snapshot.members.map {
            Member(id: $0.id, name: $0.name, role: $0.role ?? "", email: $0.email ?? "",
                   status: $0.status ?? "在岗", load: $0.load ?? 0, note: $0.note ?? "",
                   createdAt: $0.createdAt ?? "")
        }
        reports = snapshot.reports.map {
            ReportItem(id: $0.id, memberId: $0.memberId ?? 0, kind: $0.kind ?? "日报",
                       title: $0.title ?? "", content: $0.content ?? "",
                       reportDate: $0.reportDate ?? "", createdAt: $0.createdAt ?? "")
        }
        meetings = snapshot.meetings.map {
            MeetingItem(id: $0.id, title: $0.title ?? "", meetDate: $0.meetDate ?? "",
                        attendees: $0.attendees ?? "", minutes: $0.minutes ?? "",
                        createdAt: $0.createdAt ?? "")
        }
        events = snapshot.events.map {
            EventItem(id: $0.id, title: $0.title ?? "", startAt: $0.startAt ?? "",
                      endAt: $0.endAt ?? "", type: $0.type ?? "会议", place: $0.place ?? "",
                      note: $0.note ?? "", createdAt: $0.createdAt ?? "")
        }
        candidates = snapshot.candidates.map {
            Candidate(id: $0.id, name: $0.name, position: $0.position ?? "",
                      phone: $0.phone ?? "", email: $0.email ?? "", source: $0.source ?? "",
                      status: $0.status ?? "待筛选", years: $0.years ?? "", expect: $0.expect ?? "",
                      rating: $0.rating ?? 0, tags: $0.tags ?? "", resumeText: $0.resumeText ?? "",
                      note: $0.note ?? "", aiReport: $0.aiReport ?? "", interviewAt: $0.interviewAt ?? "")
        }
        jobs = snapshot.jobs.map {
            JobItem(id: $0.id, title: $0.title ?? "", dept: $0.dept ?? "", level: $0.level ?? "",
                    headcount: $0.headcount ?? 1, location: $0.location ?? "",
                    salary: $0.salary ?? "", status: $0.status ?? "招聘中", jd: $0.jd ?? "")
        }
        mailAccounts = snapshot.mailAccounts.map { account in
            // 服务端不回传密码；按地址取本地解密值，保证编辑框回显原授权码
            let local = db.query("SELECT imap_pass, smtp_pass FROM mail_accounts WHERE address=?",
                                 [account.address ?? ""]).first
            return MailAccount(
                id: account.id, provider: account.provider ?? "QQ",
                address: account.address ?? "", displayName: account.displayName ?? "",
                enabled: account.enabled ?? 1, createdAt: "",
                imapHost: account.imapHost ?? "", imapPort: account.imapPort ?? 993,
                imapTLS: account.imapTls ?? 1, imapUser: account.imapUser ?? "",
                imapPass: SecretVault.open(local?["imap_pass"] ?? ""),
                smtpHost: account.smtpHost ?? "", smtpPort: account.smtpPort ?? 465,
                smtpTLS: account.smtpTls ?? 1, smtpUser: account.smtpUser ?? "",
                smtpPass: SecretVault.open(local?["smtp_pass"] ?? ""),
                syncLimit: account.syncLimit ?? 20,
                lastSync: account.lastSync ?? "", lastError: account.lastError ?? "", lastUid: "")
        }
        mails = snapshot.mails.map { mail in
            MailItem(id: mail.id, accountId: mail.accountId ?? 0,
                     subject: mail.subject ?? "", fromName: mail.fromName ?? "",
                     fromAddr: mail.fromAddr ?? "", toAddrs: mail.toAddrs ?? "",
                     mailDate: mail.mailDate ?? "", body: mail.body ?? "",
                     folder: mail.folder ?? "收件箱", isRead: mail.isRead ?? 0,
                     isStarred: mail.isStarred ?? 0, label: mail.label ?? "",
                     createdAt: "", uid: "", htmlBody: mail.htmlBody ?? "")
        }
        mailDrafts = snapshot.mailDrafts.map {
            MailDraft(id: $0.id, accountId: $0.accountId ?? 0, toAddr: $0.toAddr ?? "",
                      subject: $0.subject ?? "", body: $0.body ?? "", tone: $0.tone ?? "正式",
                      status: $0.status ?? "草稿", createdAt: $0.createdAt ?? "")
        }
        mailOutbox = snapshot.mailOutbox.map {
            MailOutbox(id: $0.id, draftId: $0.draftId ?? 0, toAddr: $0.toAddr ?? "",
                       subject: $0.subject ?? "", body: $0.body ?? "", sendAt: $0.sendAt ?? "",
                       status: $0.status ?? "待发送", createdAt: $0.createdAt ?? "",
                       accountId: $0.accountId ?? 0)
        }
        stewardSkills = snapshot.skills.map {
            StewardSkill(id: $0.id, slug: $0.slug ?? "", name: $0.name ?? "",
                         summary: $0.summary ?? "", whenToUse: $0.whenToUse ?? "",
                         steps: $0.steps ?? "", source: $0.source ?? "manual",
                         enabled: $0.enabled ?? 1, uses: $0.uses ?? 0,
                         createdAt: $0.createdAt ?? "", updatedAt: $0.updatedAt ?? "",
                         scope: $0.scope ?? "general", tools: $0.tools ?? "",
                         allowLocal: $0.allowLocal ?? 0, template: $0.template ?? "")
        }
        talks = snapshot.talks.map {
            TalkItem(id: $0.id, memberId: $0.memberId ?? 0, talkDate: $0.talkDate ?? "",
                     summary: $0.content ?? "", status: "已沟通",
                     createdAt: $0.updatedAt ?? "")
        }
        return true
    }

    /// 监听模式切换/快照更新，收到后重新加载列表。
    func installRemoteObserver() {
        NotificationCenter.default.addObserver(forName: .wbRemoteChanged, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }
}
