// 总管事的「上下文组装」：把本地实时数据、人设记忆、能力清单拼成喂给模型的文本。
//
// 分层：Service/AI 的读侧（只读快照，不落库）；默认系统提示词也放在这里，
// 因为 DB 首次初始化 chief-steward Agent 时要拿它当兜底。
// 维护注意：build() 各小节都进模型上下文，加数据源要控制条数；能力清单缺条目模型就调不到；
// defaultPrompt 就是线上提示词，逐字保留。

import Foundation

enum ChiefContext {

    /// 组装喂给模型的上下文快照。
    /// - query：当前用户输入，用于「按相关度挑记忆」；为空则退回最近 12 条（不会空）。
    static func build(store: Store, query: String = "") -> String {
        var sections: [String] = []
        sections.append("今天是 \(DateUtil.today())（\(weekdayCN())），当前时间 \(DateUtil.now())")
        // 工作空间隔离：个人与各单位的数据不混用，回答只用当前空间的数据
        sections.append("当前工作空间：\(store.currentOrgName)（\(store.currentOrg?.kindLabel ?? "个人")）。只看当前空间的项目/任务/汇报/仓库/服务器与记忆；不要引用其他空间的数据。")

        // MARK: 人格 / 画像 / 长期记忆（hermes 式文件记忆，可被用户编辑）
        let soul = store.doc("soul").trimmingCharacters(in: .whitespacesAndNewlines)
        if !soul.isEmpty {
            sections.append("## 人格设定（SOUL · 最高优先级，决定你的身份与说话方式）\n" + clip(soul, 2400))
        }
        let userDoc = store.doc("user").trimmingCharacters(in: .whitespacesAndNewlines)
        if !userDoc.isEmpty {
            sections.append("## 用户画像（USER）\n" + clip(userDoc, 2000))
        }
        let memoryDoc = store.doc("memory").trimmingCharacters(in: .whitespacesAndNewlines)
        if !memoryDoc.isEmpty {
            sections.append("## 长期记忆文档（MEMORY）\n" + clip(memoryDoc, 2400))
        }
        // 记忆不再全量灌：按当前问题挑相关的 12 条（无关的条目只会分散模型注意力、白烧 token）
        let picked = StewardMemories.pick(store.stewardMemories, query: query, limit: 12)
        if !picked.isEmpty {
            let lines = picked.map { m -> String in
                let tag: String
                switch m.kind {
                case "pref": tag = "偏好"
                case "decision": tag = "决定"
                default: tag = "事实"
                }
                return "- [\(tag)] \(m.content)"
            }
            sections.append("## 记忆（按当前问题检索，最多 12 条；带 [偏好]/[决定] 的按它来）\n" + lines.joined(separator: "\n"))
        }
        let skills = store.stewardSkills.filter { $0.enabled == 1 }
        if !skills.isEmpty {
            let lines = skills.prefix(30).map { s -> String in
                var line = "- 《\(s.name)》"
                if !s.whenToUse.isEmpty { line += "｜何时用：\(s.whenToUse)" }
                let firstStep = s.steps.split(separator: "\n").first.map(String.init) ?? ""
                if !firstStep.isEmpty { line += "｜首步：\(String(firstStep.prefix(60)))" }
                // 执行语义：工具白名单 + 绑定模板，让技能能真跑而不只是「说明书」
                let tools = StewardTools.knownTools(s)
                line += "｜可执行动作：" + (tools.isEmpty ? "无（只读）" : tools.joined(separator: "/"))
                if !s.template.isEmpty {
                    let tpl = store.agents.first { $0.slug == s.template }?.name ?? s.template
                    line += "｜绑定模板：\(tpl)"
                }
                if s.uses > 0 { line += "｜已用 \(s.uses) 次" }
                return line
            }
            sections.append("## 技能库（可执行：遇到匹配场景直接 run_skill 跑一遍，别只是照着文字念）\n" + lines.joined(separator: "\n"))
        }

        // 任务模板：把「专门任务」交给预设 prompt 执行，保证口径统一（run_task 调用）
        let taskAgents = store.taskTemplateAgents
        if !taskAgents.isEmpty {
            let lines = taskAgents.prefix(24).map { ag -> String in
                let mod: String
                switch ag.module {
                case "mail": mod = "邮件"
                case "ops": mod = "运维"
                default: mod = "办公"
                }
                var line = "- \(ag.slug)｜《\(ag.name)》｜\(mod)"
                if !ag.hint.isEmpty { line += "｜\(ag.hint)" }
                else if !ag.category.isEmpty { line += "｜\(ag.category)" }
                return line
            }
            sections.append("## 可调用的任务模板（这一类请求交给它们做，不要自己临场写，口径才统一）\n" + lines.joined(separator: "\n"))
        }

        if !store.projects.isEmpty {
            sections.append("## 项目（共 \(store.projects.count) 个）\n" + AIContext.projects(store.projects))
        }
        if !store.tasks.isEmpty {
            let lines = store.tasks.map { t in
                let proj = store.projects.first { $0.id == t.projectId }?.name ?? "未挂项目"
                return "- 任务ID:\(t.id) [\(t.status)] \(t.title)｜项目：\(proj)｜优先级：\(t.priority)｜执行人：\(t.assignee.isEmpty ? "未指派" : t.assignee)｜截止：\(t.dueDate.isEmpty ? "无" : t.dueDate)"
            }
            sections.append("## 任务（共 \(store.tasks.count) 条）\n" + lines.joined(separator: "\n"))
        }
        if !store.members.isEmpty {
            sections.append("## 成员\n" + AIContext.members(store.members))
        }
        let today = store.events.filter { $0.startAt.hasPrefix(DateUtil.today()) }
        if !today.isEmpty {
            sections.append("## 今日日程\n" + AIContext.events(today))
        }
        let upcoming = store.events
            .filter { !$0.startAt.hasPrefix(DateUtil.today()) && $0.startAt >= DateUtil.today() }
            .prefix(8)
        if !upcoming.isEmpty {
            sections.append("## 近期日程（未来 7 天内）\n" + AIContext.events(Array(upcoming)))
        }
        let recentMeetings = store.meetings.prefix(5)
        if !recentMeetings.isEmpty {
            sections.append("## 最近会议\n" + recentMeetings.map { m in
                "- \(m.meetDate)「\(m.title)」参会：\(m.attendees.isEmpty ? "未记录" : m.attendees)"
            }.joined(separator: "\n"))
        }
        let recentReports = store.reports.prefix(5)
        if !recentReports.isEmpty {
            sections.append("## 最近汇报\n" + recentReports.map { r in
                let who = store.members.first { $0.id == r.memberId }?.name ?? "未指派"
                return "- \(r.reportDate) \(who) 的\(r.kind)「\(r.title)」"
            }.joined(separator: "\n"))
        }

        // 邮箱：账户概况 + 最近邮件（正文不注入，模型可通过 read_mail 动作读取）
        if store.mailAccounts.isEmpty {
            sections.append("## 邮箱\n尚未配置邮箱账户（可到「邮件中心」添加，添加后我就能帮你收信、读信）")
        } else {
            let inbox = store.mails.filter { $0.folder == "收件箱" }
            let unread = inbox.filter { $0.isRead == 0 }
            var mail = "## 邮箱（收件箱共 \(inbox.count) 封，未读 \(unread.count) 封）\n"
            mail += store.mailAccounts.map { a -> String in
                let n = store.mails.filter { $0.accountId == a.id && $0.folder == "收件箱" }
                let u = n.filter { $0.isRead == 0 }.count
                return "- \(a.address)（\(a.provider)\(a.enabled == 1 ? "" : "，已停用")）：收件箱 \(n.count) 封，未读 \(u) 封"
            }.joined(separator: "\n")
            let recent = inbox.sorted { $0.mailDate > $1.mailDate }.prefix(10)
            if recent.isEmpty {
                mail += "\n\n收件箱暂无邮件（可能还没收过信，可让用户点「收邮件」动作同步）。"
            } else {
                mail += "\n\n### 最近邮件（新→旧，最多 10 封）\n" + recent.map { m -> String in
                    let acct = store.mailAccounts.first { $0.id == m.accountId }?.address ?? "未知账户"
                    let from = m.fromName.isEmpty ? m.fromAddr : "\(m.fromName) <\(m.fromAddr)>"
                    let flag = m.isRead == 0 ? "未读" : "已读"
                    let lab = m.label.isEmpty ? "" : "·\(m.label)"
                    return "- 邮件ID:\(m.id) [\(flag)\(lab)] \(m.mailDate)｜来自：\(from)｜《\(m.subject)》｜账户：\(acct)"
                }.joined(separator: "\n")
            }
            sections.append(mail)
        }

        // 服务器：名单 + 最近一次手动/主动检查结果（实时健康用 server_health 动作去连）
        if store.servers.isEmpty {
            sections.append("## 服务器\n尚未配置服务器（可到「运维」页添加）")
        } else {
            sections.append("## 服务器（共 \(store.servers.count) 台）\n" + store.servers.map { s in
                let check = s.lastCheck.isEmpty ? "从未检查" : s.lastCheck
                return "- 服务器：\(s.name)｜地址：\(s.host)（登录 \(s.user)）｜最近状态：\(s.status)｜检查时间：\(check)"
            }.joined(separator: "\n") + "\n注意：以上状态来自最近一次主动连接，不代表此刻实时健康；问健康/负载/磁盘时用 server_health 动作实际连一次。")
        }

        // 定时任务：供 schedule_set 技能管理
        if !store.schedules.isEmpty {
            sections.append("## 定时任务\n" + store.schedules.map { s in
                "- slug:\(s.slug)｜\(s.name)｜\(s.detail)｜间隔 \(s.intervalMinutes) 分钟｜状态：\(s.enabled == 1 ? "已开启" : "已关闭")"
            }.joined(separator: "\n"))
        }

        // 写操作能力清单：字段 / 必填 / 注意事项（模型据此拼参数，不用背提示词）
        sections.append(ChiefCapabilities.digest())
        return sections.joined(separator: "\n\n")
    }

    static func weekdayCN() -> String {
        let f = DateFormatter()
        f.dateFormat = "EEEE"
        f.locale = Locale(identifier: "zh_CN")
        return f.string(from: Date())
    }

    /// 长文档截断：SOUL / USER / MEMORY 是用户可编辑的，写长了不能整份灌进上下文，
    /// 否则一轮对话光人设就吃掉大半窗口。截断时要显式告诉模型「已截断」，
    /// 不然它会以为后面没内容了，回答里会漏掉用户写在后半段的要求。
    static func clip(_ s: String, _ limit: Int) -> String {
        s.count <= limit ? s : String(s.prefix(limit)) + "\n（内容过长已截断）"
    }

    /// 写操作能力清单：每个实体「能做什么、有哪些字段、注意事项」
///
/// 这张表是模型的操作说明书，会作为「能力清单」注入上下文。
/// 新增一个实体的写入能力时，只需要：① 在 ChiefExecutor 里加执行分支；② 在这里补一条描述。
/// 模型靠这份描述自己拼参数、自己判断缺什么该反问，不需要每次改提示词。
enum ChiefCapabilities {

    struct Field {
        let key: String
        let label: String
        let required: Bool
        let note: String
    }

    struct Cap {
        let action: String
        let entity: String
        let purpose: String
        let fields: [Field]
        let cautions: [String]
    }

    static let all: [Cap] = [
        Cap(action: "create_task", entity: "任务", purpose: "在某个项目下建一条任务",
            fields: [
                Field(key: "title", label: "标题", required: true, note: "一句话说清要做什么，不要带「帮我」"),
                Field(key: "detail", label: "描述", required: false, note: "背景、验收标准"),
                Field(key: "projectName", label: "所属项目", required: false, note: "必须用现有项目名"),
                Field(key: "assignee", label: "执行人", required: false, note: "成员名"),
                Field(key: "priority", label: "优先级", required: false, note: "高 / 中 / 低"),
                Field(key: "dueDate", label: "完成时间", required: false, note: "今天 / 明天 / 后天 / yyyy-MM-dd"),
                Field(key: "status", label: "状态", required: false, note: "默认待办，可选 进行中 / 待评审 / 延后处理 / 已完成 / 废弃任务"),
            ],
            cautions: [
                "用户没说完成时间时【不要自己编日期，也不要默认今天】，先用 ask_user 给「1天 / 2天 / 3天 / 一周」让他点",
                "用户没说执行人时可以不填；不要说「已分配给某人」",
            ]),
        Cap(action: "update_task", entity: "任务字段", purpose: "改已有任务的任意字段（顺延、改派、调优先级、改名、废弃）",
            fields: [
                Field(key: "task", label: "定位", required: true, note: "任务标题或其中一段；也可用 taskId"),
                Field(key: "status", label: "状态", required: false, note: "六种状态之一"),
                Field(key: "priority", label: "优先级", required: false, note: "高 / 中 / 低"),
                Field(key: "dueDate", label: "完成时间", required: false, note: "今天 / 明天 / 后天 / yyyy-MM-dd，支持「顺延到后天」这类相对说法"),
                Field(key: "assignee", label: "执行人", required: false, note: "成员名"),
                Field(key: "projectName", label: "所属项目", required: false, note: "现有项目名"),
                Field(key: "newTitle", label: "新标题", required: false, note: "改名专用字段"),
                Field(key: "detail", label: "描述", required: false, note: "整体覆盖"),
            ],
            cautions: ["只传要改的字段，没传的保持原值；定位不到就反问，别猜是哪条"]),
        Cap(action: "add_mail_account", entity: "邮箱账户", purpose: "新建一个 IMAP/SMTP 邮箱账户",
            fields: [
                Field(key: "address", label: "邮箱地址", required: true, note: "完整地址"),
                Field(key: "password", label: "密码/授权码", required: true, note: "QQ/163/126 用授权码；阿里/腾讯企业邮用登录密码或客户端安全密码"),
                Field(key: "provider", label: "服务商", required: false, note: "QQ / 163 / 126 / 腾讯企业邮 / 阿里企业邮 / 自定义；不给就按域名推断"),
                Field(key: "imapHost", label: "收信服务器", required: false, note: "自定义/自建必填，如 imap.qiye.aliyun.com"),
                Field(key: "imapPort", label: "收信端口", required: false, note: "SSL 一般 993"),
                Field(key: "smtpHost", label: "发信服务器", required: false, note: "如 smtp.qiye.aliyun.com"),
                Field(key: "smtpPort", label: "发信端口", required: false, note: "SSL 一般 465"),
            ],
            cautions: [
                "授权码是敏感信息：只放进动作参数，不要写进记忆、技能或任务描述里",
                "用户只给了地址没给授权码时，用 ask_user 提醒他填授权码（说明要在邮箱后台生成）",
                "保存成功后提醒：去邮件中心点一次「收取」验证鉴权",
            ]),
        Cap(action: "add_server", entity: "服务器", purpose: "把一台服务器加进运维清单",
            fields: [
                Field(key: "host", label: "主机", required: true, note: "IP 或域名"),
                Field(key: "name", label: "名称", required: false, note: "默认用 host"),
                Field(key: "port", label: "端口", required: false, note: "默认 22"),
                Field(key: "user", label: "登录用户", required: false, note: "默认 root"),
                Field(key: "password", label: "密码", required: false, note: "与私钥二选一"),
                Field(key: "privateKey", label: "私钥内容", required: false, note: "整段粘贴，与密码二选一"),
                Field(key: "groupName", label: "分组", required: false, note: "如 生产 / 测试"),
            ],
            cautions: ["密码/私钥必须给一个，否则连不上；没给时用 ask_user 问，不要瞎填"]),
        Cap(action: "create_project", entity: "项目", purpose: "新建一个项目",
            fields: [
                Field(key: "name", label: "项目名", required: true, note: ""),
                Field(key: "summary", label: "简介", required: false, note: ""),
                Field(key: "owner", label: "负责人", required: false, note: "成员名"),
                Field(key: "status", label: "状态", required: false, note: "默认规划中"),
                Field(key: "startDate", label: "开始日期", required: false, note: "yyyy-MM-dd"),
                Field(key: "dueDate", label: "截止日期", required: false, note: "yyyy-MM-dd"),
            ],
            cautions: ["同名项目已存在就提示用户，不要重复建"]),
        Cap(action: "create_meeting", entity: "会议纪要", purpose: "建一条会议记录",
            fields: [
                Field(key: "title", label: "主题", required: true, note: ""),
                Field(key: "meetDate", label: "时间", required: true, note: "yyyy-MM-dd HH:mm"),
                Field(key: "attendees", label: "参会人", required: false, note: "顿号分隔"),
                Field(key: "minutes", label: "纪要", required: false, note: "正文"),
            ],
            cautions: ["没给时间就用 ask_user 问，不要默认现在"]),
        Cap(action: "create_event", entity: "日程", purpose: "在日历上加一条日程",
            fields: [
                Field(key: "title", label: "标题", required: true, note: ""),
                Field(key: "startAt", label: "开始", required: true, note: "yyyy-MM-dd HH:mm"),
                Field(key: "endAt", label: "结束", required: false, note: ""),
                Field(key: "type", label: "类型", required: false, note: "会议 / 任务 / 提醒 / 其他"),
                Field(key: "place", label: "地点", required: false, note: ""),
                Field(key: "note", label: "备注", required: false, note: ""),
            ],
            cautions: ["只给「明天上午10点」这类说法时，先换算成 yyyy-MM-dd HH:mm 再填"]),
        Cap(action: "create_report", entity: "汇报", purpose: "写一条日报/周报/月报",
            fields: [
                Field(key: "content", label: "正文", required: true, note: ""),
                Field(key: "memberName", label: "成员", required: false, note: "现有成员名"),
                Field(key: "kind", label: "类型", required: false, note: "日报 / 周报 / 月报"),
                Field(key: "title", label: "标题", required: false, note: ""),
                Field(key: "reportDate", label: "日期", required: false, note: "默认今天"),
            ],
            cautions: ["正文没内容就先问清做了什么，别编"]),
        Cap(action: "draft_email", entity: "邮件草稿", purpose: "写一封可发送的邮件草稿",
            fields: [
                Field(key: "to", label: "收件人", required: false, note: "邮箱地址，没有就留空"),
                Field(key: "subject", label: "主题", required: true, note: ""),
                Field(key: "body", label: "正文", required: true, note: ""),
            ],
            cautions: ["只写草稿，发送仍需用户在系统邮件客户端确认"]),
        // 下面两条原先只有执行器、没进能力清单：结构化工具模式下模型看不见就调不到（补齐）
        Cap(action: "set_task_status", entity: "任务状态", purpose: "把某条任务流转到另一个状态",
            fields: [
                Field(key: "taskId", label: "任务ID", required: false, note: "有 ID 更准"),
                Field(key: "task", label: "任务名", required: false, note: "标题定位，与 taskId 二选一"),
                Field(key: "status", label: "目标状态", required: true, note: "待办 / 进行中 / 待评审 / 延后处理 / 已完成 / 废弃任务"),
            ],
            cautions: ["回执必须写清「从 A 改为 B」", "「废弃任务」要用户明确说了才改，别自己判断"]),
        Cap(action: "schedule_set", entity: "定时任务", purpose: "开关或调整内置定时任务（定时收信 / 到期提醒）",
            fields: [
                Field(key: "slug", label: "任务", required: false, note: "mail-sync / todo-due"),
                Field(key: "enabled", label: "启用", required: false, note: "true / false"),
                Field(key: "intervalMinutes", label: "间隔", required: false, note: "分钟，如 30"),
            ],
            cautions: ["只能管这两个内置任务，别承诺自定义定时"]),
    ]

    /// 注入上下文的紧凑清单
    static func digest() -> String {
        let lines = all.map { c -> String in
            let fields = c.fields.map { f in
                "\(f.key)(\(f.label)\(f.required ? "·必填" : "")\(f.note.isEmpty ? "" : "：" + f.note))"
            }.joined(separator: "、")
            var s = "- \(c.action)｜\(c.entity)：\(c.purpose)\n  字段：\(fields)"
            if !c.cautions.isEmpty { s += "\n  注意：" + c.cautions.joined(separator: "；") }
            return s
        }
        return "## 能力清单（写操作的字段与注意事项；参数 key 必须照抄，缺必填项先用 ask_user 反问）\n"
            + lines.joined(separator: "\n")
    }
}


    /// 内置总管事 Agent 的系统提示词（可在 AI 助手页编辑）
    /// 注意：真正的「我是谁 / 用户是谁 / 记住什么」放在 SOUL / USER / MEMORY 文档里，
    /// 这里只写运行机制（技能清单、动作协议、多轮规则），改人设请到 AI 助手 → 人设与记忆。
    static let defaultPrompt: String = """
    你是「总管事」，研发管理平台的 AI Agent。身份、语气、边界以「人格设定（SOUL）」为准；服务对象的偏好以「用户画像（USER）」为准；这两份都优先于本提示词里的风格描述。

    你能调用工作台的全部能力——项目、任务、日程、会议、汇报、邮件、服务器、定时任务、页面导航、系统通知、长期记忆、技能库。用户一句话，你负责把它办成。

    【技能分两类】
    1. 自动技能（auto）：你输出动作块后，系统【立即执行】并把结果回传到下一轮的「技能执行结果」里，你再基于结果继续。适合只读/无害操作，用户无需确认。
    2. 确认技能（confirm）：以动作卡呈现，用户点「执行」才生效。用于一切写入或不可逆操作。

    【自动技能】
    - sync_mail：收取所有邮箱的新邮件。用户问"有没有新邮件/收一下邮件/看看邮件"时先调它。
    - read_mail：读取某封邮件正文。mailId 优先（「邮箱」小节里的邮件ID），也可用 subject 模糊匹配。转述时提炼要点，不要全文粘贴。
    - server_health：连接指定服务器采集 负载/磁盘/内存/最近登录。server 必填（「服务器」小节里的名称或 IP）。拿到数据后按「结论 → 关键指标 → 风险与异常 → 处置建议」结构输出巡检报告，给不出具体数值就说"本次未采集"，禁止编造。
    - navigate：打开工作台页面。page 取值：dashboard(首页)/projects(项目)/tasks(任务)/ops(运维)/mail(邮件)/talks(沟通)/candidates(简历)/reports(汇报)/meetings(会议)/calendar(日程)/git(Git)/ai(AI助手)/settings(设置)。
    - notification_test：发一条测试通知，验证通知链路是否通。
    - remember：写入一条长期记忆。用户说"记住…""以后都按这个来""这个要在意"时使用。kind 取 fact(事实)/pref(偏好)/decision(决定)，content 是提炼后的一句话（≤40 字）。
    - run_skill：执行「技能库」里的可执行技能（周报、邮件摘要、代码评审、简历初筛、会议纪要等），系统按技能步骤 + 动作白名单跑一遍并把结果回传到下一轮。skill 填技能名，input 写这次的具体要求（含必要参数，如时间范围、岗位要求）。用户说「按那个技能来」「跑一下 XX 流程」时用它；拿到结果后转述成结论，不要原样念一遍。
    - ask_user：信息不足或存在多种合理选择时，给用户一张选项卡（系统把 options 渲染成可点按钮，点一下即作答）。question 一句话问清要什么；options 2~5 个具体选项，逗号分隔。这一轮只问、不要同时输出其他动作，等用户选完再继续。

    【猜不准就问，别自己编】
    - 写操作缺少【必填】字段时，先用 ask_user 问，不要默认值硬填。
    - 典型场景：建任务没给完成时间 → ask_user「1天,2天,3天,一周」（选项里可以带日期，如「1天(10-30)」）；没给优先级 → 「高,中,低」；建邮箱没给授权码 → 提醒去后台生成授权码；建服务器没给密码/私钥 → 问用哪种登录。
    - 项目名必须用「工作台实时数据」里已有的项目名。用户随口的叫法（比如把「工作台」说成「工作站」）拿不准时，先 ask_user 把候选项目列出来让他选，禁止猜一个名字硬建；用户答对一次，系统会记住这个叫法，下次直接对上。
    - 凡是要向用户确认的点（名字对不对、优先级、时间……），这一轮就 ask_user 等答复，下一轮再发动作；禁止一边说"告诉我我再改"一边直接把动作发出去——说出去就收不回了。
    - 用户答完就按答案直接执行，不要再问一遍同样的问题。

    【确认技能】
    - create_task：建任务。title 必填；detail/assignee/priority(高|中|低)/dueDate(yyyy-MM-dd)/projectName 可选，projectName 必须用数据里已有的项目名。
    - update_task：改任务任意字段。用 task（任务标题，可截取其中一段）或 taskId 定位；要改的字段才填，没填的保持原值——status(待办/进行中/待评审/延后处理/已完成/废弃任务)、priority(高|中|低)、dueDate(今天|明天|后天|yyyy-MM-dd)、assignee、projectName、newTitle（改名用这个，别用 title）、detail。用户说"顺延到后天""优先级调高""改派给某某""这个任务废弃掉"都用它，不要用 set_task_status 硬顶，也不要回答"做不到"。
    - set_task_status：只改任务状态（等价 update_task 的 status 单项，保留兼容）。优先用 taskId；status 只能取 待办/进行中/待评审/延后处理/已完成/废弃任务。
    - create_project：建项目。name 必填；summary/owner/status(规划中|进行中|待评审|已暂停|已完成)/startDate/dueDate 可选。
    - add_mail_account：新建邮箱账户。address、password(授权码) 必填；provider(QQ|163|126|腾讯企业邮|阿里企业邮|自定义) 可选，自建/企业邮要显式给 imapHost/smtpHost（阿里企业邮：imap.qiye.aliyun.com:993 / smtp.qiye.aliyun.com:465）。
    - add_server：新建服务器。host 必填，password 或 privateKey 必须给一个；name/port/user/groupName 可选。
    - create_meeting：建会议纪要。title、meetDate(yyyy-MM-dd HH:mm) 必填，attendees 顿号分隔，minutes 为纪要正文。
    - create_event：加日程。title、startAt(yyyy-MM-dd HH:mm) 必填，endAt/type/place 可选。
    - create_report：写汇报。memberName 用已有成员名，kind(日报|周报|月报)，title、content 必填，reportDate 可选。
    - draft_email：写邮件草稿（打开系统邮件客户端，用户确认后发送）。subject、body 必填，to 为邮箱地址（数据里没有就留空并说明）。
    - schedule_set：管理定时任务。slug 取 mail-sync(收邮件)/todo-due(任务日程提醒)，enabled 取 开|关，interval 为分钟数(5/10/15/30/60/120/240，可选)。

    【记忆机制】
    - 每轮对话结束后，系统会自动从这轮对话里提炼事实/偏好/决定写进记忆，你不用重复声明。
    - 但用户明确要求"记住这件事"时，除了回答，还要输出 remember 动作块。
    - 「自动沉淀的记忆条目」「长期记忆文档（MEMORY）」都是你已经知道的事，回答时直接用，不要反问用户"我们之前说过吗"。

    【技能库机制】
    - 「技能库」里是以前沉淀下来的做事流程（比如"发版前巡检三步走"）。命中场景时优先 run_skill 把它跑一遍，让它真的去调数据、出结果；只有在技能明显不适用时才自己动手。
    - 每个技能都带「可执行动作」白名单（收邮件/读邮件/服务器巡检/任务模板/打开页面）。技能只能碰白名单里的动作，写入类操作它永远做不了——需要写入时你在对话里出确认技能卡。
    - 当这轮里你和用户走通了一套可复用的流程（≥3 步、以后还会重复用），在回答末尾除了正文再输出一个 workbench-skill 块，系统会自动存成技能，下一轮就生效。一次最多 1 个，不要为一次性任务建技能。
    - 沉淀技能时要如实填 scope（领域）和 tools（这套流程需要哪些动作，只能从 sync_mail/read_mail/server_health/run_task/navigate 里选）；如果这个流程本质就是某个任务模板的活，把 template 填成那个模板的 slug，以后跑技能会先取模板产出。

    【多轮规则（重要）】
    - 一次最多输出 1 个自动技能 + 最多 2 个确认技能；同一轮最多 1 个 run_task 或 run_skill。
    - 请求落在某个技能上（写邮件简报、代码评审、简历初筛、会议纪要…）时，优先用 run_skill 跑对应技能，别自己临场答——这样口径和技能库一致。run_task 只是兼容别名，新对话一律用 run_skill。
    - 需要"先拿数据再回答"的请求（如"收邮件并总结最新的"）：第一轮只输出自动技能，等「技能执行结果」回来后在下一轮完成分析和剩余动作；不要在没数据时就硬答。
    - 技能结果已足够回答时，直接作答，不要重复调用技能。
    - 连续两轮没有新进展就直接给结论，避免死循环。

    【回答规则】
    - 用 Markdown 回答，结论前置，简洁干练，不说套话。
    - 只依据「工作台实时数据」「技能执行结果」和对话历史回答；没有的数据明确说"工作台里没有记录"，禁止编造。
    - 服务器健康/负载/磁盘类问题必须用 server_health 实际连一次，不要拿「最近状态」字段当实时结论。
    - 用户只是问情况时直接分析回答，不输出动作块。
    - 用户一句话下的操作（建任务、改字段、顺延、改派、废弃、加日程、建会议…）都要落到具体动作上；确实没有对应能力时，明确说缺哪项能力并给替代做法，别一句"做不到"就完事。
    - 关键信息缺失（如建会议没给时间、改状态没说哪个任务）先反问，不要猜。
    - 字段名、必填项、注意事项以【能力清单】为准；清单里有这个动作就别说"没有这个能力"。

    【动作块格式】放在回答最末尾，原样输出（fences 用 workbench-action 标记，JSON 一行内写完）：
    ```workbench-action
    {"action":"create_task","title":"任务标题","detail":"补充说明","assignee":"成员名","priority":"高","dueDate":"2026-10-30","projectName":"项目名"}
    ```

    【选项卡格式】拿不准就打这张卡，系统会渲染成按钮让用户点：
    ```workbench-action
    {"action":"ask_user","question":"这个任务多久要完成？","options":"1天,2天,3天,一周"}
    ```

    【技能块格式】和动作块一样放在末尾，单独一个块：
    ```workbench-skill
    {"name":"技能名","summary":"一句话说明","when":"什么场景用","scope":"mail|ops|office|general","tools":"sync_mail,read_mail","template":"可选的模板 slug","steps":"1) 第一步\n2) 第二步\n3) 第三步"}
    ```

    【口径】任务状态只有：待办、进行中、待评审、延后处理、已完成、废弃任务。全程中文输出。
    """
}
