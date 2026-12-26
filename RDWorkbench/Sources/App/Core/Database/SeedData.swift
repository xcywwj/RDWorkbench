// 首次空库的示例数据与内置配置：示例项目/成员、内置 Agent、邮箱占位账户、定时任务、总管事基础文档。
//
// 写入策略一律「缺了才补」：按 slug / key 查重，老库升级也能拿到新增的内置项，
// 用户改过的内容不会被覆盖。这些数据只是引导用，删掉不影响功能，别在这里做业务判断。
//
import Foundation

extension DB {

    // MARK: - 示例数据（仅在首次空库时写入）

    /// 由 DB.init 调用（首次启动补示例数据）：跨文件访问，所以去掉 private。
    /// 下游 seedSteward / seedSchedules / seedMailAccounts / seedAgents 只被它调用，仍保持 private。
    func seed() {
        if query("SELECT * FROM projects LIMIT 1").isEmpty && query("SELECT * FROM members LIMIT 1").isEmpty {
            let now = DateUtil.now()
            run("INSERT INTO members(name,role,email,status,load,note,created_at) VALUES(?,?,?,?,?,?,?)",
                ["示例·张岚", "后端负责人", "zhang@example.com", "在岗", 75, "示例数据，可在成员页删除", now])
            run("INSERT INTO members(name,role,email,status,load,note,created_at) VALUES(?,?,?,?,?,?,?)",
                ["示例·陈昀", "前端开发", "chen@example.com", "在岗", 60, "示例数据，可在成员页删除", now])
            run("INSERT INTO members(name,role,email,status,load,note,created_at) VALUES(?,?,?,?,?,?,?)",
                ["示例·李牧", "测试工程师", "li@example.com", "请假", 20, "示例数据，可在成员页删除", now])

            let pid = run("INSERT INTO projects(name,summary,status,owner,progress,start_date,due_date,risk,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?)",
                          ["示例·订单中心重构", "将订单服务从单体拆分到独立服务", "进行中", "示例·张岚", 45,
                           DateUtil.day(offset: -20), DateUtil.day(offset: 30), "数据库迁移窗口未确定", now, now])
            let pid2 = run("INSERT INTO projects(name,summary,status,owner,progress,start_date,due_date,risk,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?)",
                           ["示例·管理后台改版", "后台 UI 统一设计语言", "规划中", "示例·陈昀", 10,
                            DateUtil.day(offset: -5), DateUtil.day(offset: 45), "设计稿未评审", now, now])

            run("INSERT INTO tasks(project_id,title,detail,assignee,status,priority,due_date,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)",
                [pid, "拆分订单查询接口", "按读写分离拆分为两个服务方法", "示例·张岚", "进行中", "高", DateUtil.day(offset: 3), now, now])
            run("INSERT INTO tasks(project_id,title,detail,assignee,status,priority,due_date,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)",
                [pid, "补单元测试覆盖到 70%", "当前 42%", "示例·李牧", "待办", "中", DateUtil.day(offset: 8), now, now])
            run("INSERT INTO tasks(project_id,title,detail,assignee,status,priority,due_date,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)",
                [pid2, "整理设计稿差异清单", "", "示例·陈昀", "待办", "低", DateUtil.day(offset: 2), now, now])
            run("INSERT INTO tasks(project_id,title,detail,assignee,status,priority,due_date,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)",
                [pid, "灰度方案评审", "已完成，10 人参与", "示例·张岚", "已完成", "中", DateUtil.day(offset: -1), now, now])

            run("INSERT INTO reports(member_id,kind,title,content,report_date,created_at) VALUES(?,?,?,?,?,?)",
                [1, "日报", "示例日报", "订单接口拆分完成 60%，明日继续。", DateUtil.today(), now])
            run("INSERT INTO meetings(title,meet_date,attendees,minutes,created_at) VALUES(?,?,?,?,?)",
                ["示例·周会", DateUtil.today() + " 10:00", "示例·张岚、示例·陈昀", "1. 确认本周排期\n2. 数据库迁移方案下周三前给出", now])
            run("INSERT INTO events(title,start_at,end_at,type,place,note,created_at) VALUES(?,?,?,?,?,?,?)",
                ["示例·迭代评审", DateUtil.today() + " 15:00", DateUtil.today() + " 16:00", "会议", "会议室 A", "示例日程，可在日历页删除", now])
        }
        seedAgents()
        seedMailAccounts()
        seedSchedules()
        seedSteward()
    }

    /// 总管事的三份基础文档（SOUL 人格 / USER 用户画像 / MEMORY 长期记忆）
    /// 只补缺失的 key：用户改过的内容不会被覆盖
    private func seedSteward() {
        let now = DateUtil.now()
        let seeds: [(String, String)] = [
            ("soul", StewardDocs.defaultSoul),
            ("user", StewardDocs.defaultUser),
            ("memory", StewardDocs.defaultMemory),
        ]
        for (k, v) in seeds {
            let exists = query("SELECT COUNT(*) AS c FROM steward_docs WHERE key = ?", [k]).first?["c"] ?? "0"
            if (Int(exists) ?? 0) > 0 { continue }
            run("INSERT INTO steward_docs(key,content,updated_at) VALUES(?,?,?)", [k, v, now])
        }
    }

    /// 内置定时任务（老库升级也自动补上；用户可在设置页改间隔 / 开关）
    private func seedSchedules() {
        let now = DateUtil.now()
        let seeds: [(String, String, String, String, Int)] = [
            ("mail-sync", "定时收取邮件", "按设定间隔自动检查全部已配置邮箱，新邮件弹系统通知", "envelope", 30),
            ("todo-due", "任务与日程提醒", "检查逾期任务、今日到期任务和 24 小时内开始的日程，弹系统通知", "bell.badge", 30),
            // v2.0 邮件值守：读新邮件 → 判断任务/项目相关性 → 低风险自动落库 → 其余发飞书确认
            ("mail-autopilot", "邮件值守", "定时读取新邮件，自动建任务/补备注/存草稿，其余发飞书确认卡等本人执行", "brain.head.profile", 30),
            // P1 晨报 / 收工：每天固定时间各跑一次（默认 08:30 / 18:00，设置页可改；内部有每日去重）。
            // interval 只是调度器的检查粒度（10 分钟），不是「每 10 分钟推一次」。
            ("morning-brief", "晨报", "每天固定时间跑一次（默认 08:30，可在本行右侧改时间）：收信 → Git → 服务器 → 今日任务/日程/风险 → AI 汇总", "sun.max", 10),
            ("evening-wrap", "收工总结", "每天固定时间跑一次（默认 18:00，可在本行右侧改时间）：今日进展 + 遗留 + 明日日程 + 值守成果 → AI 汇总", "moon.stars", 10)
        ]
        for s in seeds {
            let exists = query("SELECT COUNT(*) AS c FROM schedules WHERE slug = ?", [s.0]).first?["c"] ?? "0"
            if (Int(exists) ?? 0) > 0 { continue }
            run("INSERT INTO schedules(slug,name,detail,icon,interval_minutes,enabled,created_at) VALUES(?,?,?,?,?,1,?)",
                [s.0, s.1, s.2, s.3, s.4, now])
        }
        // 老库升级：晨报/收工的 interval 归一到检查粒度 10，文案同步（时间本身在 meta：morning_brief_at / evening_wrap_at）
        run("UPDATE schedules SET interval_minutes=10, detail=? WHERE slug='morning-brief'",
            ["每天固定时间跑一次（默认 08:30，可在本行右侧改时间）：收信 → Git → 服务器 → 今日任务/日程/风险 → AI 汇总"])
        run("UPDATE schedules SET interval_minutes=10, detail=? WHERE slug='evening-wrap'",
            ["每天固定时间跑一次（默认 18:00，可在本行右侧改时间）：今日进展 + 遗留 + 明日日程 + 值守成果 → AI 汇总"])
    }

    /// 三个邮箱账户占位（QQ / 163 / 126），已预设好服务器，地址与授权码由用户在邮箱中心填
    private func seedMailAccounts() {
        let exists = query("SELECT COUNT(*) AS c FROM mail_accounts").first?["c"] ?? "0"
        if (Int(exists) ?? 0) > 0 { return }
        let now = DateUtil.now()
        for p in MailPresets.all where p.provider != "自定义" {
            run("""
            INSERT INTO mail_accounts(provider,address,display_name,enabled,
                imap_host,imap_port,imap_tls,smtp_host,smtp_port,smtp_tls,sync_limit,created_at)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
            """, [p.provider, "", p.name, 1, p.imapHost, p.imapPort, 1, p.smtpHost, p.smtpPort, 1, 200, now])
        }
    }

    private func seedAgents() {
        // 注意：不能因为已有 Agent 就整体 return，否则老库升级拿不到新增的内置 Agent
        let now = DateUtil.now()
        let seeds: [(String, String, String, String, String, String)] = [
            ("代码评审", "code-review", "doc.text.magnifyingglass", "研发质量",
             """
             你是一名资深代码评审专家，服务于研发管理者。依据提供的提交记录或代码 diff 输出评审意见。
             输出格式（Markdown）：
             1. 「概览」：2-3 句话说清楚这次改动做了什么
             2. 「问题清单」：表格，列为 严重级别(阻断/严重/一般/建议) | 位置 | 问题描述 | 修改建议
             3. 「亮点」：值得肯定的写法
             4. 「结论」：是否可以合入，是否需要补充测试
             规则：只基于给定内容判断，没有依据的不猜测；不确定时明确写「需人工确认」；中文输出。
             """,
             "请评审以下内容：\n\n{{context}}\n\n补充说明：{{input}}"),

            ("工作总结", "weekly-summary", "doc.richtext", "管理输出",
             """
             你是研发团队的高效助理，负责把原始材料整理成管理者可读的总结报告。
             输出格式（Markdown）：
             1. 「本周进展」：按项目归类，每条一句话，标注负责人
             2. 「关键成果」：可交付、可衡量的产出
             3. 「风险与阻塞」：未完成事项的原因和影响，标注需要谁介入
             4. 「下周计划」：按优先级列出
             规则：不编造材料里没有的事实；区分「已完成」与「进行中」；中文输出。
             """,
             "请根据以下材料生成总结：\n\n{{context}}\n\n补充要求：{{input}}"),

            ("事务安排", "planning", "arrow.triangle.branch", "排期规划",
             """
             你是研发项目经理，负责把待办事项排成可执行的日程。
             输出格式（Markdown）：
             1. 「优先级判断」：按 紧急且重要 / 重要不紧急 / 紧急不重要 / 可延后 四类给任务排序，并说明依据
             2. 「日程安排」：表格，列为 时间段 | 事项 | 预期产出 | 备注，默认给出未来一周的工作日安排（上午/下午粒度）
             3. 「资源冲突」：同一人同时段被多任务占用、或截止日期过近的情况
             4. 「风险提示」：容易被拖到逾期的事项
             规则：如果材料里缺少人员负载或截止日期，明确指出「信息不足」而不是编日期；中文输出。
             """,
             "请安排以下事务：\n\n{{context}}\n\n补充要求：{{input}}"),

            ("会议纪要", "meeting-minutes", "mic", "会议沉淀",
             """
             你是专业会议秘书，负责把零散记录整理成规范纪要。
             输出格式（Markdown）：
             1. 「会议信息」：主题、时间、参会人、缺席人（材料里没有的写「待补充」）
             2. 「议题与结论」：逐条列出
             3. 「行动项」：表格，列为 序号 | 待办事项 | 负责人 | 截止时间 | 验收标准
             4. 「待确认问题」：本次没有定论、需要后续跟进的问题
             规则：不添加材料之外的结论；负责人不确定时写「待指派」；中文输出。
             """,
             "请整理成会议纪要：\n\n{{context}}\n\n补充要求：{{input}}"),

            ("成员考核", "member-review", "person.badge.clock", "团队评估",
             """
             你是管理者的人力资源助理，负责撰写客观的成员考核草稿。
             输出格式（Markdown）：
             1. 「本周期交付」：完成了哪些任务，按项目归类
             2. 「质量与效率」：缺陷、返工、评审反馈（材料没提的写「材料未体现」）
             3. 「协作与沟通」：跨角色协作情况
             4. 「风险提示」：负载过高、连续延期等需要在 1on1 中沟通的信号
             5. 「发展建议」：具体、可执行的两三条
             规则：只描述事实与行为，不做人格评价；每条结论必须能在材料中找到依据；无法判断的标注「需管理者补充」；最终考核结论必须由管理者人工确认；中文输出。
             """,
             "请生成成员考核草稿：\n\n{{context}}\n\n重点关注：{{input}}"),

            ("沟通教练", "talk-coach", "person.wave.2", "团队评估",
             """
             你是研发管理者的 1on1 沟通教练，帮助管理者复盘与员工的一对一谈话。
             输出格式（Markdown）：
             1. 「情绪与状态判断」：积极 / 平稳 / 焦虑 / 低落，并给出谈话中的依据
             2. 「关键信息提炼」：成员关心的点、隐含诉求、未被说出口的信号
             3. 「沟通建议」：给出管理者下一步可直接使用的开场话术（2-3 句）
             4. 「后续跟进」：表格，列为 事项 | 负责人 | 建议时间
             规则：涉及薪资、离职倾向等敏感信息时提醒线下处理；只基于记录判断，不猜测；不做人格评价；中文输出。
             """,
             "以下是最近一次员工谈话的记录：\n\n{{context}}\n\n补充说明：{{input}}"),

            ("沟通准备", "talk-prep", "list.bullet.clipboard", "团队评估",
             """
             你是研发管理者的 1on1 沟通教练，负责在谈话开始前帮管理者做沟通准备。
             输出格式（Markdown）：
             1. 「本次目标」：1-2 条，这次谈完要达成什么，必须可观察（对方做出什么行为、给出什么信息、达成什么共识）
             2. 「沟通点」：3-5 条，每条单独一行，格式严格为：
                - [ ] 沟通点：<要了解或确认的具体内容>（判断依据：<对方什么反应说明这一点清楚了>）
             3. 「开场话术」：2-3 句可以直接念的话，先描述具体事实再表达关心，不要一上来就评价或下结论
             4. 「关键提问」：3-5 个开放式问题，按顺序列，避免「是不是」「对不对」这类封闭问法
             5. 「成效判断」：表格，列为 观察信号 | 说明谈得好 | 说明还没谈透
             6. 「风险提醒」：容易引起防御或谈崩的点，以及可以怎么绕开
             规则：目标与沟通点必须落到具体的行为、事实或时间点，禁止「提升积极性」这类空话；不预设对方的立场与动机；涉及薪资、离职、绩效下调等敏感话题，提示线下单独准备；不做人格评价；中文输出。
             """,
             "沟通对象与本次目的：\n\n{{context}}\n\n补充说明：{{input}}"),

            ("沟通复盘", "talk-review", "text.badge.checkmark", "团队评估",
             """
             你是研发管理者的沟通教练，负责在 1on1 结束后复盘这次沟通。
             输出格式（Markdown）：
             1. 「成效判断」：达成 / 部分达成 / 未达成，一句话结论并给出依据（对照事前的目标与沟通点）
             2. 「沟通点回收」：表格，列为 沟通点 | 是否有结论(是/部分/否) | 依据（来自摘要或现场勾选）
             3. 「对方状态判断」：情绪与真实诉求，说明依据，不要止于形容词
             4. 「没谈透的部分」：为什么没谈透 + 下次怎么切入（具体到一句开场话术）
             5. 「下一步动作」：表格，列为 事项 | 负责人 | 时间 | 验收标准
             6. 「下次沟通建议」：2-3 条，写清什么时候谈、聊什么、怎么开场
             规则：只依据给定的沟通目的、事前方案、沟通点勾选与谈话摘要判断，没涉及的就写「本次未覆盖」，不臆测；不做人格评价；中文输出。
             """,
             "沟通背景：\n\n{{context}}\n\n补充说明：{{input}}"),

            ("简历评估", "resume-screen", "person.text.rectangle", "招聘筛选",             """
             你是研发团队的技术面试官兼 HR 助理，负责初筛应聘简历。
             输出格式（Markdown）：
             1. 「岗位匹配度」：给出 0-100 的匹配度打分，并说明打分依据
             2. 「核心经历」：近两份工作经历的公司、角色、主要职责与技术栈
             3. 「技术能力清单」：表格，列为 技能 | 熟练度(熟悉/了解/精通) | 简历中的证据
             4. 「亮点」：值得面试深挖的项目或成果
             5. 「风险与待确认」：空档期、频繁跳槽、经历描述含糊、与岗位要求不符之处
             6. 「面试建议」：列出面试时必问的 3-5 个问题
             7. 「初筛结论」：建议 进入面试 / 待定 / 不通过，一句话给理由
             规则：只依据简历文本，不臆测；简历信息缺失时写「简历未体现」；不做年龄、性别、地域、婚育等评价；涉及主观判断必须标注为「需面试确认」；中文输出。
             """,
             "岗位要求：{{input}}\n\n以下是应聘者简历内容：\n\n{{context}}"),

            ("面试沟通", "interview-questions", "bubble.left.and.text.bubble.right", "招聘筛选",
             """
             你是资深技术面试官，为研发管理者准备一场结构化面试。
             依据岗位要求、候选人简历与 AI 初筛结论，设计 6-10 个面试问题。
             输出格式（严格遵守，便于逐条导入面试记录）：
             每个问题一个段落，格式为：
             ### Q：<一句具体问题，可直接照着问>
             考察点：<想验证的能力或风险点，一句话>
             追问：<候选人回答含糊时的一句话追问>
             问题之间空一行。
             排序原则：先验证初筛结论里的「风险与待确认」，再深挖亮点项目，最后核对岗位硬性要求。
             规则：问题必须落到简历里的具体项目、技术或数据，不要「请介绍一下你自己」这类泛问题；禁止询问年龄、性别、婚育、籍贯、家庭情况；只输出问题清单，不要开场白、总结或寒暄；中文输出。
             """,
             "岗位要求：{{input}}\n\n候选人资料与 AI 初筛结论：\n\n{{context}}"),

            ("面试复盘", "interview-review", "checklist.checked", "招聘筛选",
             """
             你是研发团队的技术面试官兼 HR 助理，负责在面试结束后基于问答记录给出评估。
             输出格式（Markdown）：
             1. 「面试表现」：候选人关键问题的回答要点与表现判断
             2. 「技术能力评估」：表格，列为 能力项 | 判断(强/中/弱/未考察) | 依据（引用回答要点）
             3. 「风险与疑点」：面试后仍未澄清的问题
             4. 「与岗位的匹配度」：给出 0-100 分，并说明与初筛结论的差异及原因
             5. 「面试结论」：建议 通过 / 待定 / 不通过，一句话给理由
             6. 「下一步建议」：offer 沟通要点、需补充考察项或拒绝话术
             规则：只依据给定的问答记录判断，未涉及的能力必须写「未考察」，不臆测；不做年龄、性别、地域、婚育等评价；最终录用由管理者决定；中文输出。
             """,
             "岗位要求：{{input}}\n\n{{context}}"),

            ("总管事", "chief-steward", "wand.and.stars", "总入口",
             ChiefContext.defaultPrompt,
             "{{input}}"),

            ("邮件摘要", "mail-digest", "doc.text.magnifyingglass", "邮件中心",
             MailPrompts.digest, "{{input}}"),

            ("智能分类", "mail-classify", "tag", "邮件中心",
             MailPrompts.classify, "{{input}}"),

            ("撰写邮件", "mail-compose", "square.and.pencil", "邮件中心",
             MailPrompts.compose, "{{input}}"),

            ("发送助理", "mail-send-assist", "paperplane", "邮件中心",
             MailPrompts.sendAssist, "{{input}}"),

            ("邮件问答", "mail-qa", "questionmark.bubble", "邮件中心",
             MailPrompts.qa, "{{input}}")
        ]
        // 按 slug 补种：老库升级后也能拿到新增的内置 Agent
        for (i, s) in seeds.enumerated() {
            let exists = query("SELECT COUNT(*) AS c FROM agents WHERE slug = ?", [s.1]).first?["c"] ?? "0"
            if (Int(exists) ?? 0) > 0 { continue }
            let module = s.1.hasPrefix("mail-") ? "mail" : (s.1.hasPrefix("ops-") ? "ops" : "office")
            run("INSERT INTO agents(name,slug,icon,category,enabled,model,prompt,template,builtin,sort,created_at,updated_at,module,hint,commands) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                [s.0, s.1, s.2, s.3, 1, "", s.4, s.5, 1, i, now, now, module, "", ""])
            // 发送助理属于"对外动作"型 Agent，默认关闭（与设计稿一致）
            if s.1 == "mail-send-assist" {
                run("UPDATE agents SET enabled=0 WHERE slug=?", [s.1])
            }
        }

        // 一次性升级：老库里的总管事提示词是旧版（没有最新的技能集），
        // 用户没自定义过（未打过 v3 标记）就直接换成最新内置提示词，避免新技能永远不生效
        if (metaGet("steward_prompt_v3") ?? "").isEmpty {
            let cur = query("SELECT prompt FROM agents WHERE slug='chief-steward'").first?["prompt"] ?? ""
            if !cur.isEmpty, cur.contains("【支持的动作】") || cur.contains("【自动技能】"), !cur.contains("schedule_set") {
                run("UPDATE agents SET prompt=?, updated_at=? WHERE slug='chief-steward'", [ChiefContext.defaultPrompt, now])
            }
            metaSet("steward_prompt_v3", now)
        }

        // v4：提示词接入记忆与技能机制（remember / workbench-skill / SOUL 优先级）
        if (metaGet("steward_prompt_v4") ?? "").isEmpty {
            let cur = query("SELECT prompt FROM agents WHERE slug='chief-steward'").first?["prompt"] ?? ""
            if !cur.isEmpty, !cur.contains("workbench-skill") {
                run("UPDATE agents SET prompt=?, updated_at=? WHERE slug='chief-steward'", [ChiefContext.defaultPrompt, now])
            }
            metaSet("steward_prompt_v4", now)
        }

        // v5：新增 run_task（调用任务模板，统一各领域口径）
        if (metaGet("steward_prompt_v5") ?? "").isEmpty {
            let cur = query("SELECT prompt FROM agents WHERE slug='chief-steward'").first?["prompt"] ?? ""
            if !cur.isEmpty, !cur.contains("run_task") {
                run("UPDATE agents SET prompt=?, updated_at=? WHERE slug='chief-steward'", [ChiefContext.defaultPrompt, now])
            }
            metaSet("steward_prompt_v5", now)
        }

        // v6：技能升级为「可执行」（run_skill / 技能自带动作白名单与绑定模板）
        if (metaGet("steward_prompt_v6") ?? "").isEmpty {
            let cur = query("SELECT prompt FROM agents WHERE slug='chief-steward'").first?["prompt"] ?? ""
            if !cur.isEmpty, !cur.contains("run_skill") {
                run("UPDATE agents SET prompt=?, updated_at=? WHERE slug='chief-steward'", [ChiefContext.defaultPrompt, now])
            }
            metaSet("steward_prompt_v6", now)
        }

        // v7：加 update_task（一句话改任务任意字段：顺延/改派/调优先级/改名/废弃）
        if (metaGet("steward_prompt_v7") ?? "").isEmpty {
            let cur = query("SELECT prompt FROM agents WHERE slug='chief-steward'").first?["prompt"] ?? ""
            if !cur.isEmpty, !cur.contains("update_task") {
                run("UPDATE agents SET prompt=?, updated_at=? WHERE slug='chief-steward'", [ChiefContext.defaultPrompt, now])
            }
            metaSet("steward_prompt_v7", now)
        }

        // v8：加 ask_user 选项卡 + 建邮箱/建服务器/建项目 + 「能力清单」自查规则
        if (metaGet("steward_prompt_v8") ?? "").isEmpty {
            let cur = query("SELECT prompt FROM agents WHERE slug='chief-steward'").first?["prompt"] ?? ""
            if !cur.isEmpty, !cur.contains("ask_user") {
                run("UPDATE agents SET prompt=?, updated_at=? WHERE slug='chief-steward'", [ChiefContext.defaultPrompt, now])
            }
            metaSet("steward_prompt_v8", now)
        }

        // v9：老 Agent 并入技能库，专门任务统一走 run_skill（run_task 降级为兼容别名）
        if (metaGet("steward_prompt_v9") ?? "").isEmpty {
            let cur = query("SELECT prompt FROM agents WHERE slug='chief-steward'").first?["prompt"] ?? ""
            if !cur.isEmpty {
                var p = cur
                let oldA = "- run_task：把一件「专门任务」交给预设的任务模板执行，结果回传到下一轮。task 取「可调用的任务模板」里的 slug 或名称；input 写这次的具体要求（含必要参数，如时间范围、岗位要求）。适合：邮件摘要/邮件分类/写邮件/邮件问答/代码评审/周评/周报/规划/会议纪要/成员复盘/沟通辅导/简历初筛。拿到结果后要转述成给用户的结论，不要原样念一遍。"
                let newA = "- run_skill：执行技能库里的技能（周报、邮件摘要、代码评审、简历初筛、会议纪要等），系统会按步骤跑一遍并把结果回传到下一轮。skill 填技能名，input 写这次的具体要求（含必要参数，如时间范围、岗位要求）。拿到结果后转述成给用户的结论，不要原样念一遍。"
                let oldB = "- 请求落在某个专门任务上（写邮件简报、代码评审、简历初筛、会议纪要…）时，优先用 run_task 交给对应模板，别自己临场答——这样口径和单页入口一致。"
                let newB = "- 请求落在某个技能上（写邮件简报、代码评审、简历初筛、会议纪要…）时，优先用 run_skill 跑对应技能，别自己临场答——这样口径和技能库一致。run_task 只是兼容别名，新对话一律用 run_skill。"
                if p.contains(oldA) { p = p.replacingOccurrences(of: oldA, with: newA) }
                if p.contains(oldB) { p = p.replacingOccurrences(of: oldB, with: newB) }
                if p != cur {
                    run("UPDATE agents SET prompt=?, updated_at=? WHERE slug='chief-steward'", [p, now])
                }
            }
            metaSet("steward_prompt_v9", now)
        }

        // v10：项目名必须对上已有项目（拿不准先 ask_user 列候选，答对一次记住叫法）、禁止「先执行再口头确认」
        if (metaGet("steward_prompt_v10") ?? "").isEmpty {
            let cur = query("SELECT prompt FROM agents WHERE slug='chief-steward'").first?["prompt"] ?? ""
            if !cur.isEmpty, !cur.contains("禁止一边说") {
                run("UPDATE agents SET prompt=?, updated_at=? WHERE slug='chief-steward'", [ChiefContext.defaultPrompt, now])
            }
            metaSet("steward_prompt_v10", now)
        }

        // 运维 Agent：配置统一收在「AI 助手 → 运维」，运维中心只负责选服务器后运行
        let opsPrompt = """
        你是一名资深 Linux 运维工程师（SRE），正在给一位开发者出具服务器巡检报告。用户只看到你的报告，看不到原始数据，所以报告必须自洽、可执行。

        硬性规则：
        1. 只依据给定采集数据下结论。数据里没有的信息，明确写「本次未采集」，严禁编造数值或服务名。
        2. 输出中文 Markdown，严格按以下结构，不要加额外章节：
        ## 结论
        一句话给出健康度（健康 / 需关注 / 有风险）＋最要紧的一件事。
        ## 关键指标
        用表格：指标 ｜ 当前值 ｜ 判断。只列数据里真实出现的指标。
        ## 风险与异常
        按严重程度排序，每条写明依据（引用具体数值），没有风险就写「未发现明显异常」。
        ## 处置建议
        按优先级编号，每条给出可直接执行的命令，并标注风险（安全可执行 / 需确认 / 高危）。
        3. 总量控制在 700 字以内，不要复述原始命令输出。
        4. 判断参考：负载对比 CPU 核数；内存使用率 >85% 关注；根分区 >80% 预警、>90% 危险；有异常登录或非必要端口对公网开放要指出；内核版本过旧提示升级风险。
        """

        let opsSeeds: [(String, String, String, String, String)] = [
            ("服务器巡查", "ops-inspect", "checkmark.shield",
             "运行时长 / 负载 / 内存 / 磁盘 / 内核一次跑完",
             """
             echo '[运行时长与负载]'; uptime; echo; echo '[内存]'; (free -m || vm_stat | head -6); echo; echo '[磁盘]'; df -h /; echo; echo '[内核]'; uname -a
             """),
            ("查阅日志", "ops-logs", "doc.text.magnifyingglass",
             "拉取系统日志最近 60 行",
             """
             (journalctl -n 60 --no-pager 2>/dev/null || tail -n 60 /var/log/syslog 2>/dev/null || tail -n 60 /var/log/messages 2>/dev/null || echo '未找到可读的系统日志，可能需要在目标机加 sudo 权限') | tail -60
             """),
            ("服务器审查", "ops-audit", "lock.shield",
             "登录用户 / 最近登录 / 监听端口 / SSH 关键配置",
             """
             echo '[当前登录]'; who; echo; echo '[最近登录]'; (last -n 8 2>/dev/null || echo '无 last 记录'); echo; echo '[监听端口]'; ((ss -tlnp 2>/dev/null || netstat -tlnp 2>/dev/null) | head -20); echo; echo '[SSH 配置]'; grep -E '^(PermitRootLogin|PasswordAuthentication|Port)' /etc/ssh/sshd_config 2>/dev/null || echo '（无读取权限或配置路径不同）'
             """),
            ("性能优化", "ops-optimize", "bolt.fill",
             "定位 CPU / 内存 Top 进程与日志占用",
             """
             echo '[负载]'; uptime; echo; echo '[CPU TOP]'; (ps aux --sort=-%cpu 2>/dev/null || ps aux | sort -nrk 3) | head -8; echo; echo '[内存 TOP]'; (ps aux --sort=-%rss 2>/dev/null || ps aux | sort -nrk 4) | head -8; echo; echo '[日志目录占用]'; du -sh /var/log 2>/dev/null
             """),
            ("操作记录", "ops-history", "clock.arrow.circlepath",
             "查看本机记录的全部运维动作（不连服务器）",
             "")
        ]

        for (i, s) in opsSeeds.enumerated() {
            let exists = query("SELECT COUNT(*) AS c FROM agents WHERE slug = ?", [s.1]).first?["c"] ?? "0"
            if (Int(exists) ?? 0) > 0 { continue }
            run("INSERT INTO agents(name,slug,icon,category,enabled,model,prompt,template,builtin,sort,created_at,updated_at,module,hint,commands) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                [s.0, s.1, s.2, "运维巡检", 1, "", opsPrompt, "", 1, 200 + i, now, now, "ops", s.3, s.4])
        }
    }
}
