// 总管事的「动作协议」：模型想动手时输出的动作种类 + 参数，以及从回答正文里剥出动作块的解析器。
//
// 分层：Service/AI 的协议层（不依赖 UI 与数据库），模型输出 → ChiefAction。
// 维护注意：动作目录的唯一事实来源是 StewardTools（Service/AI/StewardSkillRunner.swift），
// isAuto / label 都从那份目录推导——别在这里再抄一份 kind 清单，历史上三处分散就是这么裂开的；
// 解析器靠 ```workbench-action 标记定位，marker 与提示词里的示例必须同步改；
// summary 是动作卡文案，改之前先想想历史会话回执的观感。

import Foundation

extension Notification.Name {
    static let wbOpenAssistant = Notification.Name("wb.openAssistant")
}

/// 助手产出的一条待执行动作
struct ChiefAction: Identifiable, Hashable {
    let id = UUID()
    let kind: String
    let args: [String: String]

    private func a(_ key: String) -> String { args[key] ?? "" }

    /// 自动技能：模型提出后系统立即执行，结果回喂给模型继续作答（只读/无害操作）。
    /// 直接从动作目录推导（catalog 里的 auto 标记），不在这里维护第二份清单；
    /// 不在目录里的一律 false —— 未知动作默认进确认流程，安全侧兜底。
    var isAuto: Bool { StewardTools.isAuto(kind) }

    var summary: String {
        switch kind {
        case "create_task":
            let s = "创建任务「\(a("title"))」"
            var tail: [String] = []
            if !a("assignee").isEmpty { tail.append("执行人 \(a("assignee"))") }
            if !a("priority").isEmpty { tail.append("优先级 \(a("priority"))") }
            if !a("dueDate").isEmpty { tail.append("截止 \(a("dueDate"))") }
            if !a("projectName").isEmpty { tail.append("项目 \(a("projectName"))") }
            return tail.isEmpty ? s : s + "（" + tail.joined(separator: " · ") + "）"
        case "set_task_status":
            let target = a("taskId").isEmpty ? a("title") : "任务 #\(a("taskId"))"
            return "把任务「\(target)」状态改为 \(a("status"))"
        case "update_task":
            let target = a("task").isEmpty ? (a("taskId").isEmpty ? "（未指定）" : "任务 #\(a("taskId"))") : a("task")
            var fields: [String] = []
            if !a("status").isEmpty { fields.append("状态→\(a("status"))") }
            if !a("priority").isEmpty { fields.append("优先级→\(a("priority"))") }
            if !a("dueDate").isEmpty { fields.append("截止→\(a("dueDate"))") }
            if !a("assignee").isEmpty { fields.append("执行人→\(a("assignee"))") }
            if !a("projectName").isEmpty { fields.append("项目→\(a("projectName"))") }
            if !a("newTitle").isEmpty { fields.append("改名→\(a("newTitle"))") }
            if !a("detail").isEmpty { fields.append("描述已更新") }
            return "修改任务「\(target)」：\(fields.isEmpty ? "（未指定改动）" : fields.joined(separator: " · "))"
        case "create_meeting":
            return "创建会议「\(a("title"))」\(a("meetDate"))"
        case "create_event":
            return "新增日程「\(a("title"))」\(a("startAt"))\(a("place").isEmpty ? "" : " @\(a("place"))")"
        case "create_report":
            return "写入\(a("kind"))「\(a("title"))」\(a("memberName").isEmpty ? "" : "（\(a("memberName"))）")"
        case "add_mail_account":
            let p = a("provider").isEmpty ? "邮箱账户" : a("provider")
            return "新建\(p)：\(a("address").isEmpty ? "（未填地址）" : a("address"))"
        case "add_server":
            return "新建服务器「\(a("name").isEmpty ? a("host") : a("name"))」\(a("host").isEmpty ? "" : "（\(a("host"))）")"
        case "create_project":
            var s = "新建项目「\(a("name"))」"
            if !a("owner").isEmpty { s += "（负责人 \(a("owner"))）" }
            return s
        case "draft_email":
            return "写邮件草稿给 \(a("to").isEmpty ? "（未填收件人）" : a("to"))：\(a("subject"))"
        case "sync_mail":
            return "收取所有邮箱的最新邮件"
        case "read_mail":
            let target = a("mailId").isEmpty ? "《\(a("subject"))》" : "邮件 #\(a("mailId"))"
            return "读取邮件 \(target)"
        case "server_health":
            return "连接服务器 \(a("server").isEmpty ? "（未指定）" : a("server")) 巡检健康状态"
        case "navigate":
            return "打开「\(a("page"))」页面"
        case "notification_test":
            return "发送一条测试通知"
        case "schedule_set":
            var s = "定时任务「\(a("slug"))」"
            if !a("enabled").isEmpty { s += a("enabled") == "开" ? " → 开启" : " → 关闭" }
            if let m = Int(a("interval")) { s += " · 间隔 \(m) 分钟" }
            return s
        case "remember":
            return "记住：\(a("content"))"
        case "run_task":
            let t = a("task").isEmpty ? "（未指定模板）" : a("task")
            let brief = a("input").isEmpty ? "" : "：" + String(a("input").prefix(24))
            return "调用任务模板「\(t)」\(brief)"
        case "run_skill":
            let s = a("skill").isEmpty ? "（未指定技能）" : a("skill")
            let brief = a("input").isEmpty ? "" : "：" + String(a("input").prefix(24))
            return "执行技能《\(s)》\(brief)"
        case "ask_user":
            return "请你确认：\(String(a("question").prefix(30)))（\(a("options"))）"

        // 本机动作：确认卡 / 动作卡要让人一眼看清「要跑什么命令、改哪个文件」
        case "read_file":
            return "读取文件：\(a("path").isEmpty ? "（未指定路径）" : a("path"))"
        case "list_dir":
            return "列目录：\(a("path").isEmpty ? "（未指定目录）" : a("path"))"
        case "fetch_url":
            return "抓取网页：\(String(a("url").prefix(60)))"
        case "run_command":
            return "执行命令：\(String(a("command").prefix(60)))"
        case "run_python":
            let firstLine = a("code").split(separator: "\n").first.map(String.init) ?? ""
            return "执行 Python：\(String(firstLine.prefix(50)))"
        case "write_file":
            let flag = a("append").trimmingCharacters(in: .whitespaces).lowercased()
            let append = ["true", "1", "yes", "追加"].contains(flag)
            let path = a("path").isEmpty ? "（未指定路径）" : a("path")
            return "\(append ? "追加" : "写")文件：\(path)（\(a("content").utf8.count) 字）"

        default:
            return "未知动作：\(kind)"
        }
    }

    /// 动作块的展示标签：自动动作直接取动作目录里的中文名，
    /// 写入类动作（必须确认，不在目录里）在这里给文案。
    var label: String {
        if let known = StewardTools.tool(kind) { return known.name }
        switch kind {
        case "create_task": return "建任务"
        case "set_task_status": return "改状态"
        case "update_task": return "改任务"
        case "create_meeting": return "建会议"
        case "create_event": return "加日程"
        case "create_report": return "写汇报"
        case "add_mail_account": return "建邮箱"
        case "add_server": return "建服务器"
        case "create_project": return "建项目"
        case "draft_email": return "写邮件"
        case "schedule_set": return "定时任务"
        default: return "动作"
        }
    }
}

/// 从模型输出里剥离动作块：返回干净正文 + 动作列表
enum ChiefActionParser {
    static let marker = "workbench-action"

    static func extract(from raw: String) -> (text: String, actions: [ChiefAction]) {
        var actions: [ChiefAction] = []
        var text = raw
        let openTag = "```\(marker)"
        while let openRange = text.range(of: openTag) {
            guard let closeRange = text.range(of: "```", range: openRange.upperBound..<text.endIndex) else {
                // 没闭合：把残留块整体拿掉，避免半截 JSON 显示给用户
                text = String(text[..<openRange.lowerBound])
                break
            }
            var body = String(text[openRange.upperBound..<closeRange.lowerBound])
            body = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if let action = parseJSON(body) { actions.append(action) }
            text.replaceSubrange(openRange.lowerBound..<closeRange.upperBound, with: "")
        }
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), actions)
    }

    private static func parseJSON(_ body: String) -> ChiefAction? {
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = obj["action"] as? String else { return nil }
        var args: [String: String] = [:]
        for (k, v) in obj where k != "action" {
            switch v {
            case let s as String: args[k] = s
            case let n as NSNumber: args[k] = n.stringValue
            default: break
            }
        }
        return ChiefAction(kind: kind, args: args)
    }
}
