import Foundation

// MARK: - 邮件值守（Mail Autopilot）：共享模型与策略
//
// 目标：把「定期读邮件 → 判断是否与任务/项目相关 → 能自动的自动做掉 → 不能的飞书确认」
// 串成一条常驻流水线。本文件只放**不依赖数据库与网络**的纯模型/策略，供三处共用：
//   1. MailAutopilot.swift（流水线、AI 解析、执行、撤销）
//   2. AutopilotView.swift（设置页值守卡与记录 sheet）
//   3. Data/Store+Autopilot.swift（读写 autopilot_runs / autopilot_items）
//
// 安全边界（与总管事一致且更严）：
//   - 自动档只做「可撤销、不对外、不承诺」的写入：建任务 / 补任务备注 / 存邮件草稿
//   - 改状态、改期、改派、建会议、建日程、改定时任务 → 一律飞书确认卡，点「执行」才落库
//   - 模型无法直接决定档位：档位由 AutopilotPolicy 按动作类型硬编码

/// 一次值守运行（对应 autopilot_runs 一行）
struct AutopilotRun: Identifiable, Hashable {
    var id: Int64 = 0
    /// schedule（定时）/ manual（设置页按钮）/ cli（命令行）/ smoke（自检）
    var trigger: String = "manual"
    /// running / ok / partial / failed / skipped
    var status: String = "running"
    var scanned: Int = 0
    var applied: Int = 0
    var awaiting: Int = 0
    var failed: Int = 0
    var summary: String = ""
    var startedAt: String = ""
    var finishedAt: String = ""

    var isRunning: Bool { status == "running" }
    /// 设置页展示用的一句话
    var oneLine: String {
        var parts: [String] = []
        parts.append("扫描 \(scanned)")
        parts.append("自动 \(applied)")
        parts.append("待确认 \(awaiting)")
        if failed > 0 { parts.append("失败 \(failed)") }
        return parts.joined(separator: " · ")
    }
}

/// 一条「邮件 → 行动项」（对应 autopilot_items 一行）
struct AutopilotItem: Identifiable, Hashable {
    var id: Int64 = 0
    var runId: Int64 = 0
    var mailId: Int64 = 0
    var mailSubject: String = ""
    var mailFrom: String = ""
    /// create_task / append_task_detail / save_mail_draft / update_task / set_task_status / create_meeting / create_event / schedule_set
    var kind: String = ""
    /// 人看的标题（模型给的 title，缺省用 kind 的中文名）
    var title: String = ""
    /// 动作参数 JSON 字符串（[String: String]）
    var payload: String = ""
    /// auto / confirm（由 AutopilotPolicy 决定，不信任模型）
    var tier: String = "confirm"
    /// awaiting / applied / skipped / failed / undone
    var status: String = "awaiting"
    var receipt: String = ""
    /// 撤销所需信息 JSON（taskId / prevDetail / draftId）
    var undo: String = ""
    var createdAt: String = ""
    var decidedAt: String = ""

    var args: [String: String] { decodeArgs(payload) }
    var undoInfo: [String: String] { decodeArgs(undo) }
    var isAwaiting: Bool { status == "awaiting" }
    var isApplied: Bool { status == "applied" }
    /// 可撤销：自动档且已执行
    var canUndo: Bool { tier == "auto" && status == "applied" && !undo.isEmpty }

    var kindName: String { AutopilotPolicy.kindName(kind) }
    var tierName: String { tier == "auto" ? "自动" : "待确认" }
    var statusName: String {
        switch status {
        case "awaiting": return "待确认"
        case "applied": return "已执行"
        case "skipped": return "已忽略"
        case "failed": return "失败"
        case "undone": return "已撤销"
        default: return status
        }
    }

    private func decodeArgs(_ s: String) -> [String: String] {
        guard !s.isEmpty, let d = s.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in o {
            if let str = v as? String { out[k] = str }
            else if let num = v as? NSNumber { out[k] = num.stringValue }
        }
        return out
    }

    /// 参数序列化为 JSON（执行器与卡片共用）
    static func encodeArgs(_ args: [String: String]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: args) else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
}

/// 模型对一封邮件的判断结果（纯数据，便于单测）
struct AutopilotPlan {
    var relevant: Bool = false
    var summary: String = ""
    var actions: [AutopilotAction] = []
}

/// 模型提出的单个行动项（档位未定，交 AutopilotPolicy 判定）
struct AutopilotAction {
    var kind: String = ""
    var title: String = ""
    var args: [String: String] = [:]
}

// MARK: - 策略：动作白名单与分级（唯一事实来源）

enum AutopilotPolicy {

    /// 自动档：可撤销、不对外、不承诺
    /// - create_task：只建本机任务，撤销=删除
    /// - append_task_detail：只追加备注，撤销=还原原描述
    /// - save_mail_draft：只存本机草稿，不会发送，撤销=删除草稿
    static let autoKinds: [String] = ["create_task", "append_task_detail", "save_mail_draft"]

    /// 确认档：可能影响承诺 / 对外 / 排期，必须本人点「执行」
    static let confirmKinds: [String] = ["update_task", "set_task_status", "create_meeting",
                                         "create_event", "schedule_set"]

    /// 支持的全部动作（其余一律丢弃，不让模型扩权）
    static var allKinds: [String] { autoKinds + confirmKinds }

    /// 返回 auto / confirm；不支持返回 nil
    static func tier(for kind: String) -> String? {
        if autoKinds.contains(kind) { return "auto" }
        if confirmKinds.contains(kind) { return "confirm" }
        return nil
    }

    static func isSupported(_ kind: String) -> Bool { tier(for: kind) != nil }

    static func kindName(_ kind: String) -> String {
        switch kind {
        case "create_task": return "建任务"
        case "append_task_detail": return "补任务备注"
        case "save_mail_draft": return "存邮件草稿"
        case "update_task": return "改任务"
        case "set_task_status": return "改任务状态"
        case "create_meeting": return "建会议"
        case "create_event": return "加日程"
        case "schedule_set": return "改定时任务"
        default: return kind
        }
    }

    /// 每个动作的必填参数（AI 输出缺字段时直接丢弃，不执行半截动作）
    static func requiredArgs(for kind: String) -> [String] {
        switch kind {
        case "create_task": return ["title"]
        case "append_task_detail": return ["task", "note"]
        case "save_mail_draft": return ["subject", "body"]
        case "update_task": return ["task"]
        case "set_task_status": return ["task", "status"]
        case "create_meeting": return ["title", "meetDate"]
        case "create_event": return ["title", "startAt"]
        case "schedule_set": return ["slug"]
        default: return []
        }
    }

    /// 参数校验：返回 nil 表示通过，否则为丢弃原因
    static func validate(kind: String, args: [String: String]) -> String? {
        guard let _ = tier(for: kind) else { return "动作不在白名单：\(kind)" }
        for key in requiredArgs(for: kind) {
            let v = (args[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if v.isEmpty { return "缺少参数 \(key)" }
        }
        return nil
    }

    /// 邮件正文里常见「不要动」的强信号：确认档动作遇到这些就不给按钮（避免自己给自己挖坑）
    static let confirmBlockWords = ["仅供参考", "无需处理", "不用管", "FYI", "fyi"]

    static func shouldSuppressConfirm(text: String) -> Bool {
        confirmBlockWords.contains { text.contains($0) }
    }

    /// 表结构约定（Store 建表用；此处仅作文档，不参与编译逻辑）
    static let schemaHint = "autopilot_runs / autopilot_items / mails.autopilot_at"
}
