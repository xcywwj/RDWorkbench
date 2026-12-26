// 确认类动作的执行器：用户在动作卡上点「执行」后，把动作真正落到本地 SQLite。
//
// 分层：Service/AI 的「写入侧」，只被 UI / 飞书通道 / 技能执行器调用，不负责解析与提示词。
// 维护注意：回执文案就是产品行为；项目名解析歧义时宁可不落库让用户挑；
// 新增写操作要三处同步（执行分支 / ChiefContext.ChiefCapabilities / 提示词确认技能说明）；
// 落库一律走 Store，不要直接碰 DB。

import Foundation
import SwiftUI
import AppKit

/// 动作执行器：全部走 Store 落库，返回给用户看的回执
@MainActor
enum ChiefExecutor {

    /// 异步执行器：本机能力（终端 / Python / 文件写入）要等进程，其它动作仍走同步 perform。
    /// 确认卡 / 飞书确认 / 自检统一调用这里；同步 entry 只处理落库类动作。
    static func performAsync(_ a: ChiefAction, store: Store) async -> String {
        if StewardTools.isLocal(a.kind) {
            return await LocalExec.performAction(a, store: store, source: "confirm")
        }
        return perform(a, store: store)
    }

    static func perform(_ a: ChiefAction, store: Store) -> String {
        // 本机动作（命令/Python/写文件）要等进程，走 performAsync；同步入口直接拒绝，避免误用
        if StewardTools.isLocal(a.kind) {
            return "❌ 本机动作需要异步执行（performAsync）"
        }
        switch a.kind {
        case "create_task": return createTask(a, store: store)
        case "set_task_status": return setTaskStatus(a, store: store)
        case "update_task": return updateTask(a, store: store)
        case "create_meeting": return createMeeting(a, store: store)
        case "create_event": return createEvent(a, store: store)
        case "create_report": return createReport(a, store: store)
        case "add_mail_account": return addMailAccount(a, store: store)
        case "add_server": return addServer(a, store: store)
        case "create_project": return createProject(a, store: store)
        case "draft_email": return draftEmail(a)
        case "schedule_set": return scheduleSet(a, store: store)
        case "remember": return remember(a, store: store)
        default: return "❌ 不支持的动作：\(a.kind)"
        }
    }

    // MARK: 项目名解析（别名记忆 → 精确 → 模糊唯一 → 歧义拦截）

    enum ProjectResolveResult {
        case resolved(Int64, String, corrected: Bool)   // 项目id、项目名、是否纠正了用户的叫法
        case ambiguous([String])                        // 候选项目名，让用户挑
        case unresolvable                               // 没有候选可列（如工作台还没建项目），走旧的未归属逻辑
    }

    /// 别名表：用户叫法 → 项目id（meta 表持久化，答对一次就记住，下次直接命中）
    static func projectAliasMap(_ store: Store) -> [String: Int64] {
        guard let raw = DB.shared.metaGet("ai_project_alias"),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        var out: [String: Int64] = [:]
        for (k, v) in obj { if let id = Int64(v) { out[k] = id } }
        return out
    }

    static func rememberProjectAlias(_ alias: String, project: Project, store: Store) {
        let key = alias.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, key != project.name else { return }   // 叫法与项目名一致时没必要记
        var raw: [String: String] = [:]
        if let r = DB.shared.metaGet("ai_project_alias"),
           let d = r.data(using: .utf8),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: String] { raw = o }
        guard raw[key] == nil else { return }   // 已有记忆不覆盖（避免错误答案冲掉正确映射）
        raw[key] = String(project.id)
        if let d = try? JSONSerialization.data(withJSONObject: raw),
           let s = String(data: d, encoding: .utf8) {
            DB.shared.metaSet("ai_project_alias", s)
        }
    }

    static func resolveProjectName(_ input: String, store: Store) -> ProjectResolveResult {
        let name = input.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return .unresolvable }
        // 1) 别名记忆：用户明确答复过的叫法直接命中
        let aliases = projectAliasMap(store)
        if let pid = aliases[name], let p = store.projects.first(where: { $0.id == pid }) {
            return .resolved(p.id, p.name, corrected: p.name != name)
        }
        // 2) 精确同名
        if let p = store.projects.first(where: { $0.name == name }) {
            return .resolved(p.id, p.name, corrected: false)
        }
        // 3) 模糊：双向包含且唯一命中（「工作站」对「工作台」不包含，走不到这，会进歧义候选）
        let fuzzy = store.projects.filter { $0.name.contains(name) || name.contains($0.name) }
        if fuzzy.count == 1, let p = fuzzy.first {
            rememberProjectAlias(name, project: p, store: store)
            return .resolved(p.id, p.name, corrected: p.name != name)
        }
        if fuzzy.count > 1 { return .ambiguous(fuzzy.map { $0.name }) }
        // 4) 完全没对上：项目少（≤5 个）时全部列出让用户挑，别硬建
        let all = store.projects.map { $0.name }
        if all.isEmpty || all.count > 5 { return .unresolvable }
        return .ambiguous(all)
    }

    // MARK: 建任务

    private static func createTask(_ a: ChiefAction, store: Store) -> String {
        let title = a.args["title"] ?? ""
        guard !title.isEmpty else { return "❌ 缺少任务标题，无法创建" }
        var t = TaskItem(title: title)
        t.detail = a.args["detail"] ?? ""
        // 执行人：能对上成员就用成员实名，对不上（外部人员/自己写错）也照样落库，不吞参数
        let assignee = (a.args["assignee"] ?? "").trimmingCharacters(in: .whitespaces)
        if !assignee.isEmpty {
            if let m = store.members.first(where: {
                $0.name == assignee || $0.name.contains(assignee) || assignee.contains($0.name)
            }) {
                t.assignee = m.name
            } else {
                t.assignee = assignee
            }
        }
        let priority = a.args["priority"] ?? ""
        t.priority = ["高", "中", "低"].contains(priority) ? priority : "中"
        t.dueDate = normalizeDate(a.args["dueDate"] ?? "")
        // 项目名：解析不出唯一项目时【不落库】，把候选抛回给用户挑，答对一次就记住叫法
        var correctedProject = ""
        let pn = (a.args["projectName"] ?? "").trimmingCharacters(in: .whitespaces)
        if !pn.isEmpty {
            switch resolveProjectName(pn, store: store) {
            case .resolved(let pid, let pname, let corrected):
                t.projectId = pid
                if corrected { correctedProject = pname }
            case .ambiguous(let candidates):
                let list = candidates.joined(separator: " / ")
                return "❓ 项目「\(pn)」没对上，任务还没建。你说的是哪个？候选：\(list)。回复项目名即可，我会记住这个叫法。"
            case .unresolvable:
                break   // 无候选可列：按旧逻辑建为未归属任务
            }
        }
        if let st = a.args["status"], TaskStatus.all.contains(st) { t.status = st }
        store.saveTask(t)
        var tail = ""
        if t.projectId != 0, let p = store.projects.first(where: { $0.id == t.projectId }) { tail = "（项目：\(p.name)）" }
        if !correctedProject.isEmpty { tail += "（已按你的叫法匹配到项目「\(correctedProject)」，下次直接说「\(pn)」我就能对上）" }
        let missingProject = pn.isEmpty || t.projectId != 0 ? "" : pn
        if !missingProject.isEmpty {
            tail += "（⚠️ 没找到项目「\(missingProject)」，已建为未归属任务，可在任务页改）"
        }
        if t.dueDate.isEmpty { tail += "（⚠️ 没解析出截止日期，可在任务页补）" }
        return "✅ 已创建任务「\(title)」\(tail)"
    }

    // MARK: 改任务状态

    private static func setTaskStatus(_ a: ChiefAction, store: Store) -> String {
        let status = a.args["status"] ?? ""
        guard !status.isEmpty else { return "❌ 缺少目标状态" }
        var target: TaskItem?
        if let idStr = a.args["taskId"], let id = Int64(idStr), id > 0 {
            target = store.tasks.first { $0.id == id }
        }
        if target == nil, let title = a.args["title"], !title.isEmpty {
            target = store.tasks.first { $0.title.contains(title) || title.contains($0.title) }
        }
        guard let task = target else { return "❌ 没找到匹配的任务，请确认标题或任务 ID" }
        guard task.status != status else { return "⚠️ 任务「\(task.title)」已经是「\(status)」，无需修改" }
        let from = task.status
        store.setTaskStatus(task.id, status)
        return "✅ 已把「\(task.title)」从 \(from) 改为 \(status)"
    }

    // MARK: 改任务（任意字段）
    //
    // 「这个任务顺延到后天」「优先级调高、改派给 deepseek」这类修改都走这里。
    // 只覆盖模型明确给出的字段，没提的字段保持原值，避免把别的字段清空。

    private static func updateTask(_ a: ChiefAction, store: Store) -> String {
        let key = (a.args["task"] ?? "").trimmingCharacters(in: .whitespaces)
        var target: TaskItem?
        if let idStr = a.args["taskId"], let id = Int64(idStr), id > 0 {
            target = store.tasks.first { $0.id == id }
        }
        if target == nil, !key.isEmpty {
            target = store.tasks.first { $0.title == key }
                ?? store.tasks.first { $0.title.contains(key) || key.contains($0.title) }
        }
        guard var t = target else {
            let pool = store.tasks.prefix(8).map { "《\($0.title)》" }.joined(separator: "、")
            return "❌ 没找到要改的任务「\(key.isEmpty ? "（未指定）" : key)」，现有任务：\(pool)"
        }

        var changes: [String] = []
        if let v = a.args["newTitle"], !v.trimmingCharacters(in: .whitespaces).isEmpty, v != t.title {
            changes.append("标题 \(t.title) → \(v)")
            t.title = v.trimmingCharacters(in: .whitespaces)
        }
        if let v = a.args["detail"], !v.isEmpty, v != t.detail {
            changes.append("描述已更新")
            t.detail = v
        }
        if let v = a.args["assignee"], !v.trimmingCharacters(in: .whitespaces).isEmpty {
            let nm = store.members.first {
                $0.name == v || $0.name.contains(v) || v.contains($0.name)
            }?.name ?? v
            if nm != t.assignee { changes.append("执行人 \(t.assignee.isEmpty ? "无" : t.assignee) → \(nm)") }
            t.assignee = nm
        }
        if let v = a.args["priority"], ["高", "中", "低"].contains(v), v != t.priority {
            changes.append("优先级 \(t.priority) → \(v)")
            t.priority = v
        }
        if let v = a.args["dueDate"], !v.isEmpty {
            let d = normalizeDate(v)
            if !d.isEmpty, d != t.dueDate {
                changes.append("截止 \(t.dueDate.isEmpty ? "无" : t.dueDate) → \(d)")
                t.dueDate = d
            }
        }
        if let v = a.args["projectName"], !v.trimmingCharacters(in: .whitespaces).isEmpty {
            switch resolveProjectName(v, store: store) {
            case .resolved(let pid, let pname, _):
                if pid != t.projectId { changes.append("项目 → \(pname)") }
                t.projectId = pid
            case .ambiguous(let candidates):
                let list = candidates.joined(separator: " / ")
                return "❓ 项目「\(v)」没对上，任务还没改。你说的是哪个？候选：\(list)。回复项目名即可，我会记住这个叫法。"
            case .unresolvable:
                changes.append("⚠️ 项目「\(v)」不存在，未改")
            }
        }
        if let v = a.args["status"], TaskStatus.all.contains(v), v != t.status {
            changes.append("状态 \(t.status) → \(v)")
            t.status = v
        }

        guard !changes.isEmpty else { return "⚠️ 没检测到实际改动（可能这些值本来就是这样）" }
        store.saveTask(t)
        return "✅ 已更新「\(t.title)」：" + changes.joined(separator: "；")
    }

    // MARK: 建会议

    private static func createMeeting(_ a: ChiefAction, store: Store) -> String {
        let title = a.args["title"] ?? ""
        guard !title.isEmpty else { return "❌ 缺少会议主题，无法创建" }
        var m = MeetingItem(title: title)
        m.meetDate = a.args["meetDate"] ?? DateUtil.now()
        m.attendees = a.args["attendees"] ?? ""
        m.minutes = a.args["minutes"] ?? ""
        store.saveMeeting(m)
        return "✅ 已创建会议「\(title)」\(m.meetDate)，可到「会议纪要」页补充纪要"
    }

    // MARK: 加日程

    private static func createEvent(_ a: ChiefAction, store: Store) -> String {
        let title = a.args["title"] ?? ""
        guard !title.isEmpty else { return "❌ 缺少日程标题，无法创建" }
        var e = EventItem(title: title)
        e.startAt = a.args["startAt"] ?? (DateUtil.today() + " 10:00")
        e.endAt = a.args["endAt"] ?? ""
        e.type = a.args["type"].flatMap { $0.isEmpty ? nil : $0 } ?? "会议"
        e.place = a.args["place"] ?? ""
        e.note = a.args["note"] ?? ""
        store.saveEvent(e)
        return "✅ 已新增日程「\(title)」\(e.startAt)，可在「日程日历」查看"
    }

    // MARK: 写汇报

    private static func createReport(_ a: ChiefAction, store: Store) -> String {
        let content = a.args["content"] ?? ""
        guard !content.isEmpty else { return "❌ 缺少汇报内容，无法写入" }
        var r = ReportItem()
        if let mn = a.args["memberName"], !mn.isEmpty,
           let member = store.members.first(where: { $0.name.contains(mn) || mn.contains($0.name) }) {
            r.memberId = member.id
        }
        r.kind = ["日报", "周报", "月报"].contains(a.args["kind"] ?? "") ? a.args["kind"]! : "日报"
        r.title = a.args["title"] ?? (r.kind + " · " + DateUtil.today())
        r.content = content
        r.reportDate = normalizeDate(a.args["reportDate"] ?? "") .isEmpty ? DateUtil.today() : normalizeDate(a.args["reportDate"] ?? "")
        store.saveReport(r)
        return "✅ 已写入\(r.kind)「\(r.title)」"
    }

    // MARK: 建邮箱账户（IMAP/SMTP）
    //
    // 用户只需要给「地址 + 授权码」，服务器地址按服务商预设自动带出；
    // 自建域名（如阿里企业邮 / 自有 Exchange）要显式给 imapHost / smtpHost。

    private static func addMailAccount(_ a: ChiefAction, store: Store) -> String {
        let address = (a.args["address"] ?? "").trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty, address.contains("@") else {
            return "❌ 缺少邮箱地址（address），例如 xcy@xcy.club"
        }
        let pass = (a.args["password"] ?? a.args["authCode"] ?? "").trimmingCharacters(in: .whitespaces)
        guard !pass.isEmpty else {
            return "❌ 缺少密码（password）。QQ/163/126 要用授权码，阿里/腾讯企业邮用登录密码或客户端安全密码"
        }
        if store.mailAccounts.contains(where: { $0.address.lowercased() == address.lowercased() }) {
            return "⚠️ 邮箱 \(address) 已经配置过了，可在邮件中心修改，不需要重复新建"
        }

        // 服务商：显式给了就用，否则按域名推断
        var provider = (a.args["provider"] ?? "").trimmingCharacters(in: .whitespaces)
        if provider.isEmpty {
            let domain = address.split(separator: "@").last.map(String.init)?.lowercased() ?? ""
            if domain == "qq.com" { provider = "QQ" }
            else if domain == "163.com" { provider = "163" }
            else if domain == "126.com" { provider = "126" }
            else if domain.hasSuffix("aliyun.com") || domain == "xcy.club" { provider = "阿里企业邮" }
            else { provider = "自定义" }
        }
        let preset = MailPresets.of(provider)

        var m = MailAccount()
        m.provider = provider
        m.address = address
        m.displayName = a.args["displayName"] ?? provider
        m.imapHost = (a.args["imapHost"] ?? "").isEmpty ? (preset?.imapHost ?? "") : a.args["imapHost"]!
        m.imapPort = Int(a.args["imapPort"] ?? "") ?? (preset?.imapPort ?? 993)
        m.imapPass = pass
        m.smtpHost = (a.args["smtpHost"] ?? "").isEmpty ? (preset?.smtpHost ?? "") : a.args["smtpHost"]!
        m.smtpPort = Int(a.args["smtpPort"] ?? "") ?? (preset?.smtpPort ?? 465)
        m.imapTLS = a.args["imapTLS"].flatMap { $0 == "0" ? 0 : 1 } ?? 1
        m.smtpTLS = a.args["smtpTLS"].flatMap { $0 == "0" ? 0 : 1 } ?? 1
        if let u = a.args["imapUser"], !u.isEmpty { m.imapUser = u }
        if let u = a.args["smtpUser"], !u.isEmpty { m.smtpUser = u }
        m.smtpPass = pass

        guard m.imapReady, m.smtpReady else {
            return """
            ❌ 服务器地址还缺，没法保存成可用账户。
            请补 imapHost / smtpHost（或告诉我服务商：QQ / 163 / 126 / 腾讯企业邮 / 阿里企业邮）。
            常见写法：
            - 阿里企业邮：imap.qiye.aliyun.com:993 / smtp.qiye.aliyun.com:465
            - 腾讯企业邮：imap.exmail.qq.com:993 / smtp.exmail.qq.com:465
            - 自建：按服务商给的 SSL 端口填（明文一般是 143 / 25）
            """
        }
        store.saveMailAccount(m)
        let hint = preset?.authHint ?? "确认已在邮箱后台开启 IMAP/SMTP"
        return "✅ 已新建邮箱 \(address)（\(provider)）｜收信 \(m.imapHost):\(m.imapPort)｜发信 \(m.smtpHost):\(m.smtpPort)\n下一步：到「邮件中心」点一次「收取」验证授权码是否有效。若报鉴权失败，多半是没用授权码（\(hint)）。"
    }

    // MARK: 建服务器

    private static func addServer(_ a: ChiefAction, store: Store) -> String {
        let host = (a.args["host"] ?? "").trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return "❌ 缺少主机地址（host），例如 10.168.1.78 或 example.com" }
        if store.servers.contains(where: { $0.host == host }) {
            return "⚠️ 服务器 \(host) 已经在清单里了，不用重复添加"
        }
        var s = ServerItem()
        s.host = host
        s.name = (a.args["name"] ?? "").isEmpty ? host : a.args["name"]!
        s.port = Int(a.args["port"] ?? "") ?? 22
        s.user = (a.args["user"] ?? "").isEmpty ? "root" : a.args["user"]!
        s.password = a.args["password"] ?? ""
        s.privateKey = a.args["privateKey"] ?? ""
        s.groupName = a.args["groupName"] ?? ""
        s.note = a.args["note"] ?? ""
        s.tags = a.args["tags"] ?? ""
        guard !s.password.isEmpty || !s.privateKey.isEmpty else {
            return "❌ 缺少登录凭据：password（密码）或 privateKey（整段私钥内容）二选一，否则连不上"
        }
        store.saveServer(s)
        let auth = s.password.isEmpty ? "私钥登录" : "密码登录"
        return "✅ 已新建服务器「\(s.name)」（\(s.user)@\(s.host):\(s.port)，\(auth)）\n下一步：说一句“巡检 \(s.name)”就能实连验证，或者到运维中心点「测试连接」。"
    }

    // MARK: 建项目

    private static func createProject(_ a: ChiefAction, store: Store) -> String {
        let name = (a.args["name"] ?? "").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return "❌ 缺少项目名（name）" }
        if store.projects.contains(where: { $0.name == name }) {
            return "⚠️ 已经有同名项目「\(name)」了"
        }
        var p = Project()
        p.name = name
        p.summary = a.args["summary"] ?? ""
        p.owner = a.args["owner"] ?? ""
        let st = a.args["status"] ?? ""
        p.status = ["规划中", "进行中", "待评审", "已暂停", "已完成"].contains(st) ? st : "规划中"
        p.startDate = normalizeDate(a.args["startDate"] ?? "")
        p.dueDate = normalizeDate(a.args["dueDate"] ?? "")
        p.risk = a.args["risk"] ?? ""
        store.saveProject(p)
        var tail: [String] = []
        if !p.owner.isEmpty { tail.append("负责人 \(p.owner)") }
        if !p.dueDate.isEmpty { tail.append("截止 \(p.dueDate)") }
        return "✅ 已新建项目「\(name)」" + (tail.isEmpty ? "" : "（" + tail.joined(separator: " · ") + "）") + "，可在「项目管理」查看"
    }

    // MARK: 写邮件草稿（调系统邮件客户端，由用户确认后发送）

    private static func draftEmail(_ a: ChiefAction) -> String {
        let to = a.args["to"] ?? ""
        let subject = a.args["subject"] ?? ""
        let body = a.args["body"] ?? ""
        guard !subject.isEmpty || !body.isEmpty else { return "❌ 邮件主题和正文都为空，无法起草" }
        var comps = URLComponents()
        comps.scheme = "mailto"
        comps.path = to
        var items: [URLQueryItem] = []
        if !subject.isEmpty { items.append(URLQueryItem(name: "subject", value: subject)) }
        if !body.isEmpty { items.append(URLQueryItem(name: "body", value: body)) }
        if !items.isEmpty { comps.queryItems = items }
        guard let url = comps.url else { return "❌ 收件人地址格式有误" }
        NSWorkspace.shared.open(url)
        return "✅ 已在邮件客户端打开草稿「\(subject)」，请确认后发送"
    }

    /// 定时任务管理（开关 / 调间隔）
    private static func scheduleSet(_ a: ChiefAction, store: Store) -> String {
        let slug = a.args["slug"] ?? ""
        guard !slug.isEmpty else { return "❌ 缺少定时任务标识，可选 mail-sync（收邮件）或 todo-due（任务/日程提醒）" }
        guard let s = store.schedules.first(where: { $0.slug == slug || $0.name.contains(slug) }) else {
            return "❌ 没找到定时任务「\(slug)」，现有：\(store.schedules.map(\.slug).joined(separator: "、"))"
        }
        var done: [String] = []
        if let en = a.args["enabled"], !en.isEmpty {
            let on = (en == "开" || en == "on" || en == "1" || en.contains("开"))
            store.setScheduleEnabled(s.id, on)
            done.append(on ? "已开启" : "已关闭")
        }
        if let ivStr = a.args["interval"], let iv = Int(ivStr), iv > 0 {
            store.setScheduleInterval(s.id, iv)
            done.append("间隔改为 \(iv) 分钟")
        }
        guard !done.isEmpty else { return "⚠️ 没有指定要改什么，请给 enabled（开/关）或 interval（分钟数）" }
        return "✅ 定时任务「\(s.name)」\(done.joined(separator: "，"))"
    }

    /// 写入一条长期记忆（用户明确要求记住时）
    private static func remember(_ a: ChiefAction, store: Store) -> String {
        let content = (a.args["content"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return "❌ 缺少要记住的内容" }
        let kind = ["fact", "pref", "decision"].contains(a.args["kind"] ?? "") ? a.args["kind"]! : "fact"
        let added = store.addMemory(kind: kind, content: content, source: "manual")
        return added ? "✅ 已记住：\(content)" : "⚠️ 这条已经记过了，没有重复写入"
    }

    /// 兼容 yyyy-MM-dd / yyyy-M-d 等写法
    /// 日期归一化：模型偶尔会写「今天」「明天」「10月30日」，统统一成 yyyy-MM-dd 再落库
    private static func normalizeDate(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return "" }
        // 只有日期的中文写法：2026年10月30日 / 2026/10/30 → 2026-10-30
        t = t.replacingOccurrences(of: "年", with: "-")
            .replacingOccurrences(of: "月", with: "-")
            .replacingOccurrences(of: "日", with: "")
            .replacingOccurrences(of: "/", with: "-")
        if let sp = t.split(separator: " ").first.map(String.init), sp != t { t = sp }   // 丢掉时间部分
        let rel: [String: Int] = ["今天": 0, "今日": 0, "明天": 1, "明日": 1,
                                  "后天": 2, "大后天": 3, "当天": 0]
        if let offset = rel[t] { return DateUtil.day(offset: offset) }
        if t.hasSuffix("天后") || t.hasSuffix("天内") {
            let num = t.replacingOccurrences(of: "天后", with: "")
                .replacingOccurrences(of: "天内", with: "")
                .replacingOccurrences(of: " ", with: "")
            if let n = Int(num) { return DateUtil.day(offset: n) }
        }
        let parts = t.split(separator: "-")
        if parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) {
            return String(format: "%04d-%02d-%02d", y, m, d)
        }
        // 只写了「10-30」这种省略年份的
        if parts.count == 2, let m = Int(parts[0]), let d = Int(parts[1]) {
            let year = Int(DateUtil.today().prefix(4)) ?? 2026
            return String(format: "%04d-%02d-%02d", year, m, d)
        }
        return t
    }
}
