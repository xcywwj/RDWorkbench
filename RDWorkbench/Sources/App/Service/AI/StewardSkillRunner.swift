// MARK: - 技能可用的动作目录（唯一事实来源）
//
// 这里是全工程「AI 能自动执行哪些动作」的唯一目录：
//   catalog    —— 所有「只读、无副作用、可自动执行」的动作（kind / 中文名 / 说明 / 是否自动 / 参数 schema）
//   skillKinds —— 其中允许技能自己调用的子集（技能白名单，顺序 = UI 展示与存库顺序）
//
// 以前这套信息散在三处（本文件的 StewardTools.all、AgentEngine.autoToolDefs、ChiefAction.isAuto），
// 注释里还写着「新增动作要三处同步」——漏一处就会出现「提示词里有、模型调不到」的割裂。
// 现在统一从这里推导：
//   - 技能白名单 / 技能库 UI / 技能包 tools 过滤：all、knownTools、tool(_:)
//   - 交给模型的工具 schema：autoToolDefs（AgentEngine.autoToolDefs 直接消费）
//   - 自动执行判定：isAuto（ChiefAction.isAuto 直接消费）
// 新增一个自动动作只改 catalog 一处（要进技能白名单再往 skillKinds 里加一条）。
//
// 安全边界：写入类动作（create_task / update_task / …）刻意不在这里，它们由
// ChiefContext.ChiefCapabilities 定义，必须用户在确认卡上点「执行」。两份清单不重叠，
// 这是「技能能自己跑」与「数据安全」的分界线——别为了省事把写入动作塞进 catalog。

import Foundation
import SwiftUI
import AppKit

enum StewardTools {

    /// 动作的一个参数（模型调用时要填的字段）
    struct Field: Hashable {
        let key: String
        let label: String
        let required: Bool
        let note: String

        init(key: String, label: String, required: Bool = false, note: String = "") {
            self.key = key
            self.label = label
            self.required = required
            self.note = note
        }
    }

    /// 一个自动执行动作的完整元数据
    struct Tool: Identifiable, Hashable {
        let kind: String
        /// 中文名（动作卡 / 技能库 UI）
        let name: String
        /// 一句话说明（技能白名单展示用）
        let desc: String
        /// 给模型看的调用说明（工具 schema 的 description，提示词口径在这里）
        let guide: String
        /// 是否自动执行：true = 只读无害、系统直接跑；false = 必须进确认流程
        let auto: Bool
        let fields: [Field]

        var id: String { kind }

        init(kind: String, name: String, desc: String, guide: String = "",
             auto: Bool = true, fields: [Field] = []) {
            self.kind = kind
            self.name = name
            self.desc = desc
            self.guide = guide.isEmpty ? desc : guide
            self.auto = auto
            self.fields = fields
        }
    }

    /// 唯一动作目录：自动执行动作 + 需要用户确认的本机动作。
    /// 顺序与 AgentEngine 交给模型的工具列表保持一致（便于对照）；技能白名单顺序看 skillKinds。
    static let catalog: [Tool] = [
        Tool(kind: "sync_mail", name: "收邮件", desc: "收取所有邮箱的最新邮件",
             guide: "收取所有邮箱的最新邮件。用户问有没有新邮件、收一下邮件时先调它"),
        Tool(kind: "read_mail", name: "读邮件", desc: "读取指定邮件正文（mailId 或 subject）",
             guide: "读取某封邮件的正文。优先用 mailId，也可用 subject 模糊匹配",
             fields: [Field(key: "mailId", label: "邮件ID", note: "数据里「最近邮件」的 ID"),
                      Field(key: "subject", label: "主题", note: "模糊匹配邮件标题")]),
        Tool(kind: "server_health", name: "服务器巡检", desc: "SSH 实连采集负载 / 磁盘 / 内存",
             guide: "SSH 实连指定服务器，采集负载/磁盘/内存/最近登录。涉及服务器状态一律先调它",
             fields: [Field(key: "server", label: "服务器", required: true, note: "名称或 IP")]),
        Tool(kind: "navigate", name: "打开页面", desc: "跳转到工作台某个页面（page=dashboard/tasks/mail…）",
             guide: "打开工作台的某个页面",
             fields: [Field(key: "page", label: "页面", required: true,
                            note: NavItem.allCases.map(\.rawValue).joined(separator: "/"))]),
        Tool(kind: "notification_test", name: "测试通知", desc: "发一条系统通知验证链路",
             guide: "发一条系统通知，验证通知链路是否通"),
        Tool(kind: "remember", name: "记入长期记忆", desc: "把一句话写进长期记忆",
             guide: "写入一条长期记忆。用户说「记住…」「以后都按这个来」时使用",
             fields: [Field(key: "content", label: "内容", required: true, note: "提炼后的一句话，≤40 字"),
                      Field(key: "kind", label: "类型", note: "fact/pref/decision")]),
        Tool(kind: "run_task", name: "任务模板", desc: "调用预设任务模板跑一次（task=slug，input=要求）",
             guide: "兼容别名：老的任务模板接口，现在模板都已并入技能库。优先用 run_skill",
             fields: [Field(key: "task", label: "模板或技能", required: true, note: "「技能库」里的名称"),
                      Field(key: "input", label: "要求", note: "这次的具体要求")]),
        Tool(kind: "run_skill", name: "执行技能", desc: "执行技能库里的一个技能",
             guide: "执行技能库里的某个可执行技能（周报、邮件摘要、代码评审、简历初筛、会议纪要等）。匹配到技能就用这个，系统会按步骤跑一遍并回传结果",
             fields: [Field(key: "skill", label: "技能", required: true, note: "技能名"),
                      Field(key: "input", label: "要求", note: "这次的具体要求")]),
        Tool(kind: "ask_user", name: "等你确认", desc: "给用户一张选项卡",
             guide: "信息不足或存在多种合理选择时，给用户一张选项卡让他点。这一轮只问，不要同时输出其他动作",
             fields: [Field(key: "question", label: "问题", required: true, note: "一句话问清要什么"),
                      Field(key: "options", label: "选项", required: true, note: "2~5 个具体选项，逗号分隔")]),

        // —— 本机能力（终端 / Python / 文件 / 网页）——
        // 默认关闭：设置里打开「本地 AI 能力」总开关才可用；技能还要在技能库单独勾「允许本机执行」。
        // 只读类（read_file / list_dir / fetch_url）auto=true 自动执行；
        // 有副作用类（run_command / run_python / write_file）auto=false，必须用户在确认卡上点「执行」。
        Tool(kind: "read_file", name: "读文件", desc: "读取本机文件（最多 64KB）",
             guide: "本机能力（默认关闭，需在「设置 → 本地 AI 能力」打开总开关）：读取本机一个文件的文本内容，最多返回前 64KB。只读，可自动执行。",
             fields: [Field(key: "path", label: "路径", required: true, note: "支持 ~ 与相对路径（相对本地能力根目录）")]),
        Tool(kind: "list_dir", name: "列目录", desc: "列出目录下的文件与子目录",
             guide: "本机能力（默认关闭，需先打开总开关）：列出一个目录下的文件与子目录（最多 200 项）。只读，可自动执行。",
             fields: [Field(key: "path", label: "路径", required: true, note: "支持 ~ 与相对路径")]),
        Tool(kind: "fetch_url", name: "抓网页", desc: "抓取 http/https 页面正文（需确认）",
             guide: "本机能力（默认关闭，需先打开总开关且允许联网）：抓取一个网页的正文（最多 128KB）。只支持 http/https。联网属于对外发送数据，必须用户确认后才会执行——防止模型把本机内容拼进 URL 带出去。",
             auto: false,
             fields: [Field(key: "url", label: "网址", required: true, note: "只支持 http / https")]),
        Tool(kind: "run_command", name: "跑命令", desc: "执行一条终端命令（需确认）",
             guide: "本机能力（默认关闭，需先打开总开关）：用 /bin/bash -c 执行一条终端命令。有副作用，必须用户确认后才会执行；涉及删除/改配置/重启/装包这类操作，先说明会改什么再请求确认。",
             auto: false,
             fields: [Field(key: "command", label: "命令", required: true, note: "一条 shell 命令（走 bash -c）")]),
        Tool(kind: "run_python", name: "跑 Python", desc: "执行一段 Python3 代码（需确认）",
             guide: "本机能力（默认关闭，需先打开总开关）：执行一段 Python3 代码并返回输出。有副作用，必须用户确认后才会执行。",
             auto: false,
             fields: [Field(key: "code", label: "代码", required: true, note: "完整可运行的 Python3 片段")]),
        Tool(kind: "write_file", name: "写文件", desc: "写入 / 追加本机文件（需确认）",
             guide: "本机能力（默认关闭，需先打开总开关）：把内容写入或追加到本机文件。有副作用，必须用户确认后才会执行；覆盖已有文件前先说明影响。",
             auto: false,
             fields: [Field(key: "path", label: "路径", required: true, note: "支持 ~ 与相对路径"),
                      Field(key: "content", label: "内容", required: true, note: "要写入的文本"),
                      Field(key: "append", label: "追加", note: "true=追加到文件末尾；false 或不填=覆盖")]),
    ]

    /// 技能白名单（技能能自己调的动作子集）。顺序 = 技能库 UI 展示 / tools 字段存库顺序，保持历史顺序别乱动。
    static let skillKinds: [String] = ["sync_mail", "read_mail", "server_health",
                                       "run_task", "navigate", "notification_test"]

    /// 本机动作（终端 / Python / 文件 / 网页）。默认关闭，技能还要 allowLocal == 1 才放行。
    /// 顺序 = 技能库「本机动作」区展示顺序，也是 confirmLocalToolDefs 的来源顺序。
    static let localKinds: [String] = ["read_file", "list_dir", "fetch_url",
                                       "run_command", "run_python", "write_file"]

    /// 技能白名单视图（只读动作）。历史调用点（UI / SkillPack / ChiefContext / 沉淀解析）都用这个。
    static let all: [Tool] = StewardTools.skillKinds.compactMap { StewardTools.tool($0) }

    /// 技能没配白名单时的默认可用动作（全是只读采集类）
    static let defaultTools = ["sync_mail", "read_mail", "server_health", "run_task"]

    static func tool(_ kind: String) -> Tool? { StewardTools.catalog.first { $0.kind == kind } }

    static func label(_ kind: String) -> String { StewardTools.tool(kind)?.name ?? kind }

    static func desc(_ kind: String) -> String { StewardTools.tool(kind)?.desc ?? "" }

    /// 是否自动执行（只读 / 无害）。不在目录里的一律 false —— 默认走确认流程，安全侧兜底。
    static func isAuto(_ kind: String) -> Bool { StewardTools.tool(kind)?.auto ?? false }

    /// 是否在技能白名单里（技能能自己调的只读动作）
    static func isSkillAllowed(_ kind: String) -> Bool { StewardTools.skillKinds.contains(kind) }

    /// 是否本机动作（终端 / Python / 文件 / 网页）
    static func isLocal(_ kind: String) -> Bool { StewardTools.localKinds.contains(kind) }

    /// hermes / Claude-Code 的工具名 → 本工程的动作 kind。
    /// 技能文件（SKILL.md 的 allowed-tools / tools）里常见 Bash / Read / Write / WebFetch 这些名字，
    /// 不归一的话「技能里写了工具、模型却调不到」。其余名字原样返回。
    static func canonicalKind(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        switch s.lowercased() {
        case "bash", "shell", "terminal", "exec", "run_shell", "sh", "zsh":
            return "run_command"
        case "python", "python3", "py", "run_python":
            return "run_python"
        case "read", "cat", "view", "read_file", "readfile":
            return "read_file"
        case "write", "edit", "write_file", "writefile":
            return "write_file"
        case "webfetch", "web_fetch", "web-fetch", "web_extract", "fetch", "http_get", "fetch_url":
            return "fetch_url"
        case "ls", "list_files", "list_dir", "listdir":
            return "list_dir"
        default:
            return s
        }
    }

    /// 把一条动作的 kind 归一（参数原样保留；参数别名在 SkillRunner.normalize 里处理）
    static func canonicalAction(_ a: ChiefAction) -> ChiefAction {
        let kind = StewardTools.canonicalKind(a.kind)
        guard kind != a.kind else { return a }
        return ChiefAction(kind: kind, args: a.args)
    }

    /// 技能实际可用的动作：
    /// 1) 先把 tools 字段里的 hermes / Claude-Code 名字归一到我们的 kind（去重保序）；
    /// 2) 普通动作只放行技能白名单（skillKinds）——别用 catalog 过滤，catalog 里还有 remember / run_skill
    ///    这类"自动但不是只读"的动作，让技能碰 remember 就等于给技能写记忆的权限；
    /// 3) 本机动作只有该技能显式授权（allowLocal == 1）才放行 —— 技能默认碰不到本机。
    static func knownTools(_ skill: StewardSkill) -> [String] {
        let declared = skill.toolList.isEmpty ? StewardTools.defaultTools : skill.toolList
        // toolList 只按逗号切；hermes 的 allowed-tools 也可能是空格 / 顿号 / 竖线分隔，这里再兜一层
        let raws = declared.flatMap { item -> [String] in
            item.split(whereSeparator: { ",，、 /|;；\n\t".contains($0) }).map(String.init)
        }
        var seen = Set<String>()
        var out: [String] = []
        for raw in raws {
            let kind = StewardTools.canonicalKind(raw)
            guard !kind.isEmpty, seen.insert(kind).inserted else { continue }
            if StewardTools.isLocal(kind) {
                guard skill.allowLocal == 1 else { continue }
            } else if !StewardTools.isSkillAllowed(kind) {
                continue
            }
            out.append(kind)
        }
        return out
    }

    /// 自动执行动作的 schema（AgentEngine 工具列表消费）。既有 9 个动作顺序不变，
    /// 末尾追加只读本机动作（read_file / list_dir / fetch_url）。
    static let autoToolDefs: [(name: String, desc: String, fields: [ChiefContext.ChiefCapabilities.Field])] =
        StewardTools.catalog.filter { $0.auto }.map { StewardTools.toolDef($0) }

    /// 需要用户确认的本机动作（run_command / run_python / write_file）：
    /// AgentEngine 拼进工具列表，模型调用后走确认卡，用户点「执行」才真正运行。
    /// 类型与 autoToolDefs 一字不差，两处共用 `toolDef` 映射。
    static let confirmLocalToolDefs: [(name: String, desc: String, fields: [ChiefContext.ChiefCapabilities.Field])] =
        StewardTools.catalog.filter { !$0.auto && StewardTools.isLocal($0.kind) }
            .map { StewardTools.toolDef($0) }

    /// Tool → AgentEngine 工具定义（三元组）的统一映射，autoToolDefs / confirmLocalToolDefs 共用
    private static func toolDef(_ t: Tool) -> (name: String, desc: String,
                                               fields: [ChiefContext.ChiefCapabilities.Field]) {
        (name: t.kind,
         desc: t.guide,
         fields: t.fields.map {
             ChiefContext.ChiefCapabilities.Field(key: $0.key, label: $0.label,
                                                 required: $0.required, note: $0.note)
         })
    }
}

// MARK: - 自动技能执行器（对话 / 技能执行 / 首页共用）
//
// 这里放的是「自动执行」的动作：收信、读信、巡检、导航、跑任务模板，以及只读本机动作
// （读文件 / 列目录 / 抓网页）。写入类动作（建任务、改库）一律走 ChiefExecutor（必须用户点确认）；
// 有副作用的本机动作（跑命令 / 跑 Python / 写文件）在对话侧同样走确认卡。
//
// 本机动作的「该不该执行」不在这一层判断：对话侧由 AgentEngine 分自动/确认，
// 技能侧由 StewardTools.knownTools 检查 skill.allowLocal（默认 0，技能碰不到本机）。
// 这里只负责执行并留痕（LocalExec.performAction 会写 local_exec_log）。

@MainActor
enum ChiefSkills {

    /// 统一入口：执行一条自动技能，返回喂给模型的文本
    static func perform(_ a: ChiefAction, store: Store) async -> String {
        switch a.kind {
        case "sync_mail": return await syncMail(store: store)
        case "read_mail": return readMail(a, store: store)
        case "server_health": return await serverHealth(a, store: store)
        case "navigate": return navigate(a)
        case "run_task": return await runTask(a, store: store)
        case "notification_test":
            Notifier.post(title: "总管事 · 测试通知", body: "通知链路正常，新邮件、任务到期都会从这里提醒你", route: "settings")
            return "✅ 已发出一条测试通知（macOS 右上角横幅），点击可跳到设置页"
        // 本机动作（终端 / Python / 文件 / 网页）：统一交给 LocalExec.performAction
        // （内部做参数校验 + 写审计日志，source 记 "skill"）。
        // 授权交给调用方：技能侧只放行 allowLocal == 1 的技能（见 StewardTools.knownTools），
        // 对话侧的自动/确认分级在 AgentEngine 里判断，这里不重复判断总开关（LocalExec 会透传原因）。
        case "read_file", "list_dir", "fetch_url", "run_command", "run_python", "write_file":
            return await LocalExec.performAction(a, store: store, source: "skill")
        default: return ChiefExecutor.perform(a, store: store)
        }
    }

    // MARK: 收邮件

    static func syncMail(store: Store) async -> String {
        let r = await MailService.syncAll(store: store)
        var out: String
        if r.errors.isEmpty {
            out = "已检查 \(r.accounts) 个邮箱，新增 \(r.newMails) 封邮件。"
        } else {
            out = "已检查 \(r.accounts) 个邮箱，新增 \(r.newMails) 封；部分失败：\(r.errors.joined(separator: "；"))。"
        }
        let recent = store.mails.filter { $0.folder == "收件箱" }
            .sorted { $0.mailDate > $1.mailDate }.prefix(5)
        if !recent.isEmpty {
            out += "\n当前收件箱最新的 5 封：\n" + recent.map { m -> String in
                let from = m.fromName.isEmpty ? m.fromAddr : m.fromName
                let flag = m.isRead == 0 ? "未读" : "已读"
                return "- 邮件ID:\(m.id) [\(flag)] \(m.mailDate)｜\(from)｜《\(m.subject)》"
            }.joined(separator: "\n")
        }
        return out
    }

    // MARK: 读邮件

    static func readMail(_ a: ChiefAction, store: Store) -> String {
        var mail: MailItem?
        if let idStr = a.args["mailId"], let id = Int64(idStr), id > 0 {
            mail = store.mails.first { $0.id == id }
        }
        if mail == nil {
            let sub = a.args["subject"] ?? ""
            if !sub.isEmpty { mail = store.mails.first { $0.subject.contains(sub) || sub.contains($0.subject) } }
        }
        guard let m = mail else { return "❌ 没找到匹配的邮件，请确认邮件ID或主题" }
        store.setMailRead(m.id, true)
        let acct = store.mailAccounts.first { $0.id == m.accountId }?.address ?? "未知账户"
        let from = m.fromName.isEmpty ? m.fromAddr : "\(m.fromName) <\(m.fromAddr)>"
        let body = m.body.isEmpty ? "（无纯文本正文，可到邮件中心查看）" : String(m.body.prefix(1200))
        return """
        主题：《\(m.subject)》
        发件人：\(from)｜时间：\(m.mailDate)｜账户：\(acct)｜文件夹：\(m.folder)
        正文（\(m.body.count > 1200 ? "截断" : "全文")）：
        \(body)
        """
    }

    // MARK: 服务器巡检

    static func serverHealth(_ a: ChiefAction, store: Store) async -> String {
        let name = (a.args["server"] ?? "").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return "❌ 缺少服务器名，请告诉我要巡检哪台" }
        guard let server = store.servers.first(where: {
            $0.name.contains(name) || name.contains($0.name) || $0.host == name
        }) else { return "❌ 没找到匹配的服务器「\(name)」，请确认名称或 IP" }

        let cmds = ["uptime", "df -h 2>/dev/null | head -12",
                    "free -m 2>/dev/null || head -5 /proc/meminfo", "who 2>/dev/null | tail -5"]
        var dump = ""
        var failCount = 0
        for cmd in cmds {
            let r = await SSHClient.run(server, command: cmd, timeout: 20)
            if r.exitCode == 255 { failCount += 1 }
            dump += "\n[$ \(cmd)]\nexit=\(r.exitCode)\n\(r.output.isEmpty ? "（无输出）" : r.output)\n"
            store.addServerCommand(ServerCommand(
                serverId: server.id, serverName: server.name, command: cmd,
                output: String(r.output.prefix(6000)), exitCode: Int(r.exitCode),
                duration: r.duration, source: "ai"))
        }
        store.updateServerStatus(server.id, failCount == cmds.count ? "连接失败" : "可连接")
        if failCount == cmds.count { return "❌ 服务器 \(server.name)（\(server.host)）连接失败，请检查网络、账号或密钥" }
        if dump.count > 8000 { dump = String(dump.prefix(8000)) + "\n（数据过长已截断）" }
        return "服务器：\(server.name)（\(server.host)）\n采集时间：\(DateUtil.now())\n采集数据：\n\(dump)"
    }

    // MARK: 页面导航

    static func navigate(_ a: ChiefAction) -> String {
        let page = a.args["page"] ?? ""
        guard let nav = NavItem(rawValue: page) else {
            let pages = NavItem.allCases.map(\.rawValue).joined(separator: "/")
            return "❌ 页面标识无效：\(page)，可选 \(pages)"
        }
        NotificationCenter.default.post(name: .wbNavigate, object: nav.rawValue)
        return "✅ 已打开「\(nav.title)」页面"
    }

    // MARK: 任务模板（一次调用，不新建常驻 Agent）

    static func runTask(_ a: ChiefAction, store: Store) async -> String {
        let key = (a.args["task"] ?? "").trimmingCharacters(in: .whitespaces)
        let input = (a.args["input"] ?? "").trimmingCharacters(in: .whitespaces)

        // 老 Agent 已并入技能库：名字能匹配到技能时直接跑技能，旧调用语义不变
        if !key.isEmpty,
           let skill = store.stewardSkills.first(where: { $0.slug == key || $0.name == key })
            ?? store.stewardSkills.first(where: { $0.slug.contains(key) || $0.name.contains(key) || key.contains($0.name) }) {
            let out = await SkillRunner.run(skill, input: input, store: store)
            return out.ok
                ? "✅ 技能《\(skill.name)》执行完成，结果如下：\n\n" + out.text
                : "❌ 技能《\(skill.name)》没有产出结论"
        }

        let pool = store.taskTemplateAgents
        guard !key.isEmpty else {
            return "❌ 缺少任务模板名，可用：" + pool.map { "\($0.name)(\($0.slug))" }.joined(separator: "、")
        }
        let matched = pool.first { $0.slug == key || $0.name == key }
            ?? pool.first { $0.slug.contains(key) || $0.name.contains(key) || key.contains($0.name) }
        guard let agent = matched else {
            let skills = store.stewardSkills.map { $0.name }.joined(separator: "、")
            return "❌ 没找到任务模板「\(key)」。老 Agent 已并入技能库，可用技能：" + (skills.isEmpty ? "（暂无）" : skills)
        }
        let context = ChiefContext.build(store: store)
        do {
            let res = try await AgentRunner.run(slug: agent.slug, context: context,
                                                input: input, store: store)
            var out = res.content
            if out.count > 5000 { out = String(out.prefix(5000)) + "\n（结果过长已截断）" }
            return "✅ 任务模板「\(agent.name)」执行完成，结果如下：\n\n" + out
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return "❌ 任务模板「\(agent.name)」执行失败：\(msg)"
        }
    }
}

// MARK: - 技能执行引擎
//
// 沉淀下来的技能 = 步骤（怎么干）+ 动作白名单（能碰什么）+ 可选任务模板（素材来源）。
// 执行时：先跑绑定模板拿素材 → 模型按步骤决定要调哪些动作 → 系统只放行白名单内的动作
// → 结果回喂 → 最多三轮收尾。白名单外的动作一律拦下，技能碰不到写入类操作；
// 本机动作（终端/Python/文件/网页）还要技能在技能库显式勾「允许本机执行」才放行（默认关闭）。
//
// 无动作、无模板的「纯提示词技能」（大都是从老 Agent 迁移来的）直接走单轮直答：
// 不需要动作块协议，一次模型调用就能出结论，少一轮无效等待、也少一次失败重试的机会。

struct SkillRunOutput {
    var text: String = ""
    var trace: [String] = []
    var usedTemplate: String = ""
    /// 每轮模型的原始返回（动作块未解析时，从这里能看出模型到底说了什么）
    var rawRounds: [String] = []
    /// 本次执行真实消耗的 tokens（各轮 AIClient.chat 的 totalTokens 之和，不含模板调用）
    var tokens: Int = 0
    /// 本次执行墙钟耗时（秒）
    var duration: TimeInterval = 0
    /// 实际调了几轮模型
    var rounds: Int = 0
    /// 执行模式：「动作循环」/「单轮直答」
    var mode: String = ""
    /// 任务被取消（关面板 / 切页）时为 true，此时不写运行留痕
    var cancelled: Bool = false
    /// 技能执行完是否有可给用户看的结论
    var ok: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

@MainActor
enum SkillRunner {

    /// 动作循环最多几轮
    private static let maxRoundLimit = 3
    /// 每轮最多执行几个动作（与系统提示词里承诺的一致，超出部分丢弃并留痕）
    private static let maxActionsPerRound = 2
    /// 技能嵌套深度：run_task 可以调技能，技能里又能调 run_task，模型一旦套娃就会成倍烧 tokens
    private static let maxNestingDepth = 2
    @TaskLocal private static var nestingDepth = 0

    /// 对外入口（签名不变）。嵌套太深时直接拒绝，不再往模型发请求。
    static func run(_ skill: StewardSkill, input: String, store: Store,
                    onStep: ((String) -> Void)? = nil) async -> SkillRunOutput {
        if SkillRunner.nestingDepth >= SkillRunner.maxNestingDepth {
            var out = SkillRunOutput()
            out.mode = "已拒绝"
            out.cancelled = false
            out.trace.append("❌ 技能嵌套调用过深（技能里又调技能），已停止本次执行")
            out.text = out.trace.last ?? ""
            return out
        }
        return await SkillRunner.$nestingDepth.withValue(SkillRunner.nestingDepth + 1) {
            await SkillRunner.runBody(skill, input: input, store: store, onStep: onStep)
        }
    }

    private static func runBody(_ skill: StewardSkill, input: String, store: Store,
                                onStep: ((String) -> Void)? = nil) async -> SkillRunOutput {
        var out = SkillRunOutput()
        let started = Date()
        let allowed = StewardTools.knownTools(skill)
        let allowedSet = Set(allowed)
        var material = ""
        var modelName = AIClient.loadConfig().model

        // 1) 绑定的任务模板：先拿专业素材（口径与单页入口一致）。
        // 模板调用自己会写一条 ai_runs（AgentRunner 内），所以它的 tokens 不重复算进技能这条。
        if !skill.template.isEmpty, !Task.isCancelled {
            if let agent = store.agents.first(where: { $0.slug == skill.template && $0.enabled == 1 }) {
                onStep?("正在执行绑定模板《\(agent.name)》…")
                do {
                    let r = try await AgentRunner.run(slug: agent.slug,
                                                      context: ChiefContext.build(store: store),
                                                      input: input, store: store)
                    material = r.content
                    out.usedTemplate = agent.name
                    out.trace.append("✅ 模板《\(agent.name)》已执行（\(r.content.count) 字）")
                } catch {
                    if Task.isCancelled {
                        out.cancelled = true
                        out.trace.append("模板《\(agent.name)》执行已中止")
                    } else {
                        let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                        out.trace.append("❌ 模板《\(agent.name)》执行失败：\(msg)")
                    }
                }
            } else {
                out.trace.append("⚠️ 绑定的任务模板「\(skill.template)」不存在或已停用，本次跳过模板")
            }
        }

        // 2) 执行模式：没有可调用动作 → 单轮直答（有没有模板素材都一样：
        //    没有动作就没有"动作结果回喂"的循环，多转几轮只会重复同一个问题）。
        let directAnswer = allowed.isEmpty
        out.mode = directAnswer ? "单轮直答" : "动作循环"
        if directAnswer {
            out.trace.append("本技能没有可调用的动作，走单轮直答（只调一次模型，不等动作块）")
        }

        let system = systemPrompt(skill: skill, allowed: allowed, direct: directAnswer)
        let maxRounds = directAnswer ? 1 : SkillRunner.maxRoundLimit
        var results: [String] = []
        var finalText = ""
        var executed = Set<String>()
        var lastFailures: [String] = []
        /// 已提示过「本机动作未授权」的 kind，避免每轮重复往上下文里塞同一条提示
        var reportedBlockedLocal = Set<String>()

        // 最多 3 轮：1 轮「读技能 + 要数据」，之后每次动作结果回喂算一轮。
        // 和 AgentEngine 一样留着上限，避免模型在同一个动作上打转。
        for round in 1...maxRounds {
            if Task.isCancelled { out.cancelled = true; break }
            out.rounds = round

            let payload = buildPayload(skill: skill, input: input, store: store,
                                       allowed: allowed, material: material, results: results,
                                       round: round, lastFailures: lastFailures, direct: directAnswer)

            do {
                let res = try await AIClient.chat(system: system, user: payload, model: nil, maxTokens: 2200)
                // 真实留痕：tokens 取网关返回的 total_tokens（以前的代码固定写 0）
                out.tokens += res.totalTokens
                if !res.model.isEmpty { modelName = res.model }
                out.rawRounds.append(res.content)

                let (text, rawActions) = ChiefActionParser.extract(from: res.content)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { finalText = text }

                // 先把动作名归一（hermes / Claude-Code 的 Bash / Read / Write / WebFetch… → 我们的 kind），
                // 再按白名单过滤：越权动作拦下并留痕；本机动作未授权时给出明确原因，别让模型以为只是"超权"。
                let actions = rawActions.map { StewardTools.canonicalAction($0) }
                var blockedLocalThisRound = false
                for d in actions where !allowedSet.contains(d.kind) {
                    if StewardTools.isLocal(d.kind) {
                        out.trace.append("⛔️ 本机动作未授权：\(d.label)（技能库未勾选「允许本机执行」）")
                        if reportedBlockedLocal.insert(d.kind).inserted {
                            results.append("""
                            ### ⛔️ 权限提示
                            本机动作「\(d.label)（\(d.kind)）」没有执行：本机动作需要在技能库给该技能勾选「允许本机执行」，并且设置里的本地能力总开关要打开。
                            本次请改用已有数据和只读动作完成；确实需要本机操作时，在结论里说明需要用户授权，不要反复请求同一个本机动作。
                            """)
                        }
                        blockedLocalThisRound = true
                    } else {
                        out.trace.append("⛔️ 超出技能权限，已拦下：\(d.label)")
                    }
                }
                let permitted = actions.filter { allowedSet.contains($0.kind) }
                if permitted.isEmpty {
                    // 模型只提了未授权的本机动作：再给它一轮改口的机会，别直接把「我要执行…」的空话当结论。
                    if blockedLocalThisRound, round < maxRounds { continue }
                    break
                }

                if permitted.count > SkillRunner.maxActionsPerRound {
                    out.trace.append("ℹ️ 本轮动作超过 \(SkillRunner.maxActionsPerRound) 个，按技能协议只执行前 \(SkillRunner.maxActionsPerRound) 个")
                }

                var newResults = 0
                lastFailures = []
                for raw in permitted.prefix(SkillRunner.maxActionsPerRound) {
                    if Task.isCancelled { out.cancelled = true; break }
                    let call = normalize(raw, store: store)
                    let key = actionKey(call)
                    if executed.contains(key) {
                        out.trace.append("⏭ 已有结果，跳过重复动作：\(call.label)")
                        continue
                    }
                    executed.insert(key)
                    onStep?("执行：\(call.summary)")
                    let r = await ChiefSkills.perform(call, store: store)
                    let line = r.split(separator: "\n").first.map(String.init) ?? ""
                    out.trace.append(line.isEmpty ? "✅ \(call.label) 已执行" : line)
                    results.append("### \(call.label)\n\(r)")
                    newResults += 1
                    if r.hasPrefix("❌") {
                        if r.contains("本地能力未开启") {
                            // 总开关是用户侧配置，不是模型参数问题：不催它重试，直接提示用户去开
                            results.append("### ⛔️ 本机能力未开启\n用户还没在「设置 → 本地 AI 能力」打开总开关，本次所有本机动作都不会成功。请改用已有数据作答，并在结论里提醒用户去开启。")
                            out.trace.append("⛔️ 本机能力未开启（需用户在设置里打开总开关）")
                        } else {
                            lastFailures.append(call.label)
                        }
                    }
                }
                if out.cancelled { break }
                if newResults == 0 {
                    // 本轮全是重复动作，再转一轮也不会有新数据，直接让模型收尾
                    out.trace.append("ℹ️ 本轮动作之前都执行过，没有新数据，直接收尾")
                    break
                }
            } catch {
                // 关面板 / 切页会取消 Task：这时不记「模型调用失败」，也不写运行留痕
                if Task.isCancelled {
                    out.cancelled = true
                    break
                }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                out.trace.append("❌ 模型调用失败：\(msg)")
                if finalText.isEmpty { finalText = "❌ " + msg }
                break
            }
        }

        // 3) 模型只输出动作、没给结论文案时，把采集到的原始结果兜底给用户，
        //    否则 UI 会出现「跑完了但一片空白」。取消的场景不兜底（别伪造结论）。
        if !out.cancelled,
           finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !results.isEmpty {
            finalText = "（模型没有给出结论，以下是本次执行采集到的原始结果）\n\n" + results.joined(separator: "\n\n")
            out.trace.append("⚠️ 模型未给出结论，已回退展示原始执行结果")
        }

        out.text = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        out.duration = Date().timeIntervalSince(started)

        if out.cancelled {
            out.trace.append("已中止（不计入技能使用次数与运行留痕）")
            return out
        }

        store.markSkillUsed(skill.id)
        store.addRun(AIRun(agentId: 0, agentName: "技能·\(skill.name)",
                           model: modelName,
                           input: String(input.prefix(400)), output: out.text,
                           tokens: out.tokens, duration: out.duration))
        return out
    }

    // MARK: - 提示词

    private static func systemPrompt(skill: StewardSkill, allowed: [String], direct: Bool) -> String {
        if direct {
            return """
            你在执行「研发管理工作台」里沉淀下来的一个技能：《\(skill.name)》。
            这个技能没有可调用的动作——直接基于「模板产出」「工作台实时数据」和本次要求，按步骤把要求办成。

            【规则】
            - 严格按「技能定义」里的步骤走，不要改造成别的流程。
            - 只依据「工作台实时数据」「模板产出」和本次要求说话；没有的数据明确说"工作台里没有记录"，禁止编造。
            - 最终回答用 Markdown，结论前置：先给结果，再给关键数据，最后风险/待办（有就写）。
            - 回答里不要出现"技能""步骤"这些机制词，直接把结果给用户。
            - 信息不够就直接说清缺什么，不要输出动作块。
            """
        }
        return """
        你在执行「研发管理工作台」里沉淀下来的一个技能：《\(skill.name)》。
        你的任务不是解释这个技能，而是把这次要求真正办成。

        【规则】
        - 严格按「技能定义」里的步骤走，不要改造成别的流程。
        - 需要实时数据（邮件、服务器、某个任务模板的产出）时，在回答末尾输出 workbench-action 动作块，系统会立即执行并把结果放到下一轮的「执行结果」。
        - 动作块的参数必须填全：调用 server_health 时 server 填「服务器」小节里的名称或 IP；调 read_mail 时 mailId 用「最近邮件」里的邮件ID；调 navigate 时 page 用页面标识。参数缺失导致执行失败的话，下一轮必须带上参数重试同一个动作，不要跳过。
        - 只能用【允许的动作】里列出的动作（\(allowed.joined(separator: "、"))）；越权的动作会被系统拦下，不要尝试。
        - 带「本机」标记的动作会碰用户电脑：只读类（读文件/列目录/抓网页）先取数据；有副作用的（跑命令/跑 Python/写文件）一次只做一件，同一条命令不要重复执行，改文件前先看清楚路径。
        - 每轮最多 \(SkillRunner.maxActionsPerRound) 个动作。数据够了就直接给结论，不要重复调同一个动作。
        - 最终回答用 Markdown，结论前置：先给结果，再给关键数据，最后风险/待办（有就写）。
        - 只依据「工作台实时数据」「模板产出」「执行结果」说话；没有的数据明确说"工作台里没有记录"，禁止编造。
        - 回答里不要出现"技能""步骤""动作块"这些机制词，直接把结果给用户。

        【动作块格式】放在回答最末尾，JSON 一行：
        ```workbench-action
        {"action":"sync_mail"}
        ```
        """
    }

    private static func buildPayload(skill: StewardSkill, input: String, store: Store,
                                     allowed: [String], material: String, results: [String],
                                     round: Int, lastFailures: [String], direct: Bool) -> String {
        var payload = "【工作台实时数据】\n" + ChiefContext.build(store: store)

        payload += "\n\n【技能定义】\n名称：《\(skill.name)》"
        let when = skill.whenToUse.isEmpty ? skill.summary : skill.whenToUse
        if !when.isEmpty { payload += "\n适用场景：\(when)" }
        payload += "\n步骤：\n" + (skill.steps.isEmpty ? "（未写步骤，按名称和场景合理执行）" : skill.steps)

        if !allowed.isEmpty {
            payload += "\n\n【允许的动作】\n"
                + allowed.map { kind in
                    let local = StewardTools.isLocal(kind) ? "（本机）" : ""
                    return "- \(kind)（\(StewardTools.label(kind))）\(local)：\(StewardTools.desc(kind))"
                }.joined(separator: "\n")
        } else if !direct {
            payload += "\n\n【允许的动作】\n（本技能没有可用动作，只能基于已有数据作答）"
        }

        if !material.isEmpty {
            payload += "\n\n【模板产出（可直接使用，不要重复跑模板）】\n" + String(material.prefix(4000))
        }
        if !results.isEmpty {
            var joined = results.joined(separator: "\n\n")
            if joined.count > 12000 {
                joined = String(joined.prefix(12000)) + "\n（执行结果过长已截断）"
            }
            payload += "\n\n【执行结果】\n" + joined
        }
        payload += "\n\n【本次要求】\n" + (input.isEmpty ? "按技能步骤完整执行一遍，给出结论。" : input)

        if round > 1 {
            if lastFailures.isEmpty {
                payload += "\n\n（上一轮动作已执行完毕，请基于「执行结果」直接收尾作答，不要重复已成功的动作。）"
            } else {
                payload += "\n\n（上一轮这些动作失败：\(lastFailures.joined(separator: "、"))。先看「执行结果」里的 ❌ 原因，补齐参数后重试同一个动作；已成功的动作不要重试。）"
            }
        }
        return payload
    }

    // MARK: - 参数补全 / 去重

    /// 参数确定性补全：模型漏填时，能用工作台数据推断的就帮它补上（不是猜测，是唯一值推导）
    private static func normalize(_ a: ChiefAction, store: Store) -> ChiefAction {
        var args = a.args
        // 先把空白参数清掉，省得下游拿到 "" 当成「填了」
        for (k, v) in args {
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { args.removeValue(forKey: k) } else { args[k] = t }
        }

        switch a.kind {
        case "server_health":
            // 只有一台在管服务器时直接用那台；多台则保留错误，逼模型下一轮指定
            if args["server"] == nil, store.servers.count == 1 {
                args["server"] = store.servers[0].name
            }

        case "read_mail":
            // mailId 填了非数字（模型把主题塞进来了）→ 当成 subject
            if let id = args["mailId"], Int64(id) == nil {
                if (args["subject"] ?? "").isEmpty { args["subject"] = id }
                args.removeValue(forKey: "mailId")
            }
            // 既没 mailId 也没 subject，且收件箱只有一封未读 → 那封就是唯一值
            if args["mailId"] == nil, (args["subject"] ?? "").isEmpty {
                let unread = store.mails.filter { $0.folder == "收件箱" && $0.isRead == 0 }
                if unread.count == 1 { args["mailId"] = String(unread[0].id) }
            }

        case "navigate":
            // 模型常写「邮件」「邮箱中心」这类中文页面名，映射回 NavItem 的标识
            if let raw = args["page"], let hit = resolvePage(raw) {
                args["page"] = hit
            }

        case "run_task":
            // 没写 task，但本次要求里点到了唯一一个启用中的技能 → 用它
            if args["task"] == nil, let text = args["input"], !text.isEmpty {
                let pool = store.stewardSkills.filter { $0.enabled == 1 && !$0.name.isEmpty }
                let hits = pool.filter { text.contains($0.name) }
                if hits.count == 1, let only = hits.first { args["task"] = only.name }
            }

        case "read_file", "list_dir", "write_file":
            // hermes / Claude-Code 的技能常用 file_path / dir / text 这些参数名，统一成我们的 path / content
            alias(&args, from: ["file_path", "filepath", "filename", "dir", "directory"], to: "path")
            alias(&args, from: ["text", "new_string", "newText"], to: "content")

        case "fetch_url":
            alias(&args, from: ["uri", "link", "href"], to: "url")

        case "run_command":
            alias(&args, from: ["cmd", "shell_command"], to: "command")

        case "run_python":
            alias(&args, from: ["script", "python", "source"], to: "code")

        default:
            break
        }
        return ChiefAction(kind: a.kind, args: args)
    }

    /// 参数别名 → 标准名：只在标准名缺失时搬一次，别覆盖模型已经填对的值
    private static func alias(_ args: inout [String: String], from keys: [String], to target: String) {
        guard args[target] == nil else { return }
        for key in keys {
            if let v = args[key], !v.isEmpty {
                args[target] = v
                args.removeValue(forKey: key)
                return
            }
        }
    }

    /// 中文页面别名：模型常把 page 写成「邮件」「任务看板」这类说法，按这张表映射回 NavItem 标识。
    /// 只做完全匹配（归一后），不做模糊匹配，避免「任务」被猜成别的页面。
    private static let pageAliases: [String: String] = [
        "首页": "dashboard", "看板": "dashboard", "仪表盘": "dashboard",
        "总管事": "assistant",
        "项目": "projects", "项目管理": "projects",
        "任务": "tasks", "任务看板": "tasks",
        "运维": "ops", "运维中心": "ops", "服务器": "ops",
        "邮件": "mail", "邮箱": "mail", "邮箱中心": "mail", "收件箱": "mail",
        "沟通": "talks", "员工沟通": "talks",
        "简历": "candidates", "简历管理": "candidates", "招聘": "candidates",
        "汇报": "reports", "总结": "reports", "汇报与总结": "reports",
        "会议": "meetings", "会议纪要": "meetings",
        "日程": "calendar", "日历": "calendar", "日程日历": "calendar",
        "git": "git", "git审阅": "git", "代码评审": "git",
        "ai": "ai", "ai助手": "ai", "智能体": "ai",
        "设置": "settings", "配置": "settings",
    ]

    /// 页面标识归一：接受 rawValue、中文标题、中文别名、大小写变体
    private static func resolvePage(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if NavItem(rawValue: s) != nil { return s }
        let low = s.lowercased()
        if let hit = NavItem.allCases.first(where: { $0.rawValue == low }) { return hit.rawValue }
        if let alias = pageAliases[low] { return alias }
        return NavItem.allCases.first { $0.title == s }?.rawValue
    }

    /// 动作去重键：kind + 归一后的参数（同一动作同一参数只跑一次）
    private static func actionKey(_ a: ChiefAction) -> String {
        let args = a.args.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        return a.kind + "|" + args
    }
}

// MARK: - 同名技能归并（存量数据修复）
//
// 保存与导入已经按名字归一（防止再产生同名不同 slug），但历史库里可能已经存在两份：
// 一份是迁移来的老 Agent（slug 是英文标识，steps 存的是整段任务提示词），
// 一份是从 skills/*.md 读进来的（slug 是名字哈希）。这里提供「保留一条 + 补空字段 + 删重复」，
// 由技能库页手动触发——删数据要用户点头，不在启动时自动跑。

enum StewardSkillDedupe {

    /// 名称归一：去首尾空白 + 小写（中文不受影响）。库内匹配、导出、导入共用这一套口径。
    static func canonicalName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 只返回有重复的分组，组内已按「保留优先级」排好：启用 → 用得多的 → id 小的
    static func duplicateGroups(_ skills: [StewardSkill]) -> [[StewardSkill]] {
        var map: [String: [StewardSkill]] = [:]
        for s in skills {
            let key = canonicalName(s.name)
            guard !key.isEmpty else { continue }
            map[key, default: []].append(s)
        }
        return map.values
            .filter { $0.count > 1 }
            .map { $0.sorted(by: keepFirst) }
            .sorted { ($0.first?.name ?? "") < ($1.first?.name ?? "") }
    }

    /// 归并全部同名分组，返回（合并的组数，删除的重复行数）
    @discardableResult
    @MainActor
    static func mergeAll(store: Store) -> (groups: Int, removed: Int) {
        var groups = 0
        var removed = 0
        for group in duplicateGroups(store.stewardSkills) {
            let n = merge(group, store: store)
            guard n > 0 else { continue }
            groups += 1
            removed += n
        }
        return (groups, removed)
    }

    /// 归并一组：保留第一条（启用 / 常用 / 更早），其余非空字段补进保留条，然后删重复行与其 .md
    @discardableResult
    @MainActor
    static func merge(_ group: [StewardSkill], store: Store) -> Int {
        guard group.count > 1 else { return 0 }
        let sorted = group.sorted(by: keepFirst)
        var keeper = sorted[0]
        let dropped = Array(sorted.dropFirst())
        for other in dropped { keeper = overlay(keeper, with: other) }

        // 先删重复行再写保留条：Store.saveSkill 现在还会按名称兜底匹配，
        // 留着重复行时有可能命中错误的那一行（两条同 slug 的极端情况），先删干净最稳。
        for d in dropped {
            store.deleteSkill(d.id)
            removeWorkspaceFile(for: d)
        }
        store.saveSkill(keeper, overwriteExec: true)
        StewardWorkspace.writeSkill(keeper)
        return dropped.count
    }

    private static func keepFirst(_ a: StewardSkill, _ b: StewardSkill) -> Bool {
        if a.enabled != b.enabled { return a.enabled > b.enabled }
        if a.uses != b.uses { return a.uses > b.uses }
        return a.id < b.id
    }

    /// 保留条不为空就保留，只补空字段（不拿重复行覆盖用户已经看到的内容）。
    /// 注意 allowLocal 不参与合并：保留条没勾就不扩权（安全侧），合并后要不要本机授权由用户在技能库重新勾。
    private static func overlay(_ keeper: StewardSkill, with other: StewardSkill) -> StewardSkill {
        var k = keeper
        if k.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { k.summary = other.summary }
        if k.whenToUse.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { k.whenToUse = other.whenToUse }
        if k.steps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { k.steps = other.steps }
        if k.template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { k.template = other.template }
        if k.tools.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { k.tools = other.tools }
        if k.scope.isEmpty || k.scope == "general" { if !other.scope.isEmpty { k.scope = other.scope } }
        if k.source.isEmpty || k.source == "file" { if !other.source.isEmpty { k.source = other.source } }
        return k
    }

    /// 删掉重复行对应的工作区 .md：不删的话下次启动「文件 → 库」会把旧内容又合回来
    private static func removeWorkspaceFile(for s: StewardSkill) {
        let dir = StewardWorkspace.skillsDir.standardizedFileURL
        let slug = s.slug.isEmpty ? StewardDocs.slugify(s.name) : s.slug
        let url = dir.appendingPathComponent(slug + ".md").standardizedFileURL
        guard url.path.hasPrefix(dir.path + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
