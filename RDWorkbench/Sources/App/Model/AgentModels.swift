// AI 助手域模型：Agent 配置、运行记录、定时任务，以及总管事的人格文档 / 长期记忆 / 技能。
//
// 这几个模型都直接映射单表，字段含义看字段注释；真正决定 Agent 能干什么的是 prompt 与
// module / commands / migrated 这几个字段（配置入口统一在「AI 助手」，业务模块只管运行）。
// 技能 StewardSkill 的 scope/tools/template 是提示词之外的「可执行」语义，解析在执行层
// Service/AI/StewardSkillRunner.swift，这里只负责存。
//
import Foundation

struct AgentItem: Identifiable, Hashable {
    var id: Int64 = 0
    var name: String = ""
    var slug: String = ""
    var icon: String = "cpu"
    var category: String = ""
    var enabled: Int = 1
    var model: String = ""
    var prompt: String = ""
    var template: String = "{{context}}\n\n{{input}}"
    var builtin: Int = 0
    var sort: Int = 0
    var createdAt: String = ""
    var updatedAt: String = ""

    /// 归属模块：office（办公）/ mail（邮件）/ ops（运维）
    /// Agent 的配置入口统一在「AI 助手」，各业务模块只负责运行
    var module: String = "office"
    /// 卡片副标题 / 用途说明（运维 Agent 显示在卡片上）
    var hint: String = ""
    /// 运维 Agent 的采集命令：一行一条，为空表示不连服务器（本地动作）
    var commands: String = ""
    /// 已并入技能库：纯提示词型 Agent 迁移成技能后置 1，配置列表里不再出现
    var migrated: Int = 0

    var isOps: Bool { module == "ops" }
    var commandList: [String] {
        commands.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }
}

// MARK: - 总管事：人格文档 / 记忆 / 技能（参照 hermes 的 SOUL.md / USER.md / MEMORY.md / SKILL.md）

/// 一份人格或记忆文档（soul / user / memory），用户可在 AI 助手页直接编辑
struct StewardDoc {
    var key: String = ""
    var content: String = ""
    var updatedAt: String = ""
}

/// 一条自动沉淀的长期记忆
struct StewardMemory: Identifiable, Hashable {
    var id: Int64 = 0
    var kind: String = "fact"      // fact（事实）/ pref（偏好）/ decision（决定）
    var content: String = ""
    var source: String = "auto"    // auto（自动沉淀）/ manual（用户手动）
    var createdAt: String = ""
}

/// 一条程序性技能（对应 hermes 的 SKILL.md）：什么场景用 + 分步做法
struct StewardSkill: Identifiable, Hashable {
    var id: Int64 = 0
    var slug: String = ""
    var name: String = ""
    var summary: String = ""
    var whenToUse: String = ""
    var steps: String = ""
    var source: String = "auto"    // auto（对话中自动生成）/ manual（手动新建）
    var enabled: Int = 1
    var uses: Int = 0
    var createdAt: String = ""
    var updatedAt: String = ""

    // 执行语义：让技能从「说明书」变成「真能跑」
    var scope: String = "general"  // mail（邮件）/ ops（运维）/ office（办公）/ general（通用）
    var tools: String = ""         // 可调用动作白名单（逗号分隔），空 = 只读默认集
    var allowLocal: Int = 0        // 是否允许本机执行（终端/Python/文件写入）；默认 0，需在技能库显式勾选
    var template: String = ""      // 绑定的任务模板 slug（可选）：先跑模板拿素材，再按步骤加工

    /// 白名单解析（去空、去重、保序）
    var toolList: [String] {
        var seen = Set<String>()
        return tools.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 是否已授权本机执行（终端 / Python / 文件写入）
    var allowsLocal: Bool { allowLocal == 1 }

    /// 实际可用于执行的动作（未配置则回落到只读默认集）
    var effectiveTools: [String] {
        toolList.isEmpty ? StewardTools.defaultTools : toolList
    }
}

/// 定时任务（设置页可管理；调度逻辑见 Scheduler.swift）
struct ScheduleItem: Identifiable, Hashable {
    var id: Int64 = 0
    var slug: String = ""              // 任务标识：mail-sync / todo-due
    var name: String = ""
    var detail: String = ""
    var icon: String = "timer"
    var intervalMinutes: Int = 30
    var enabled: Int = 1
    var lastRun: String = ""
    var lastResult: String = ""
    var createdAt: String = ""
}

struct AIRun: Identifiable, Hashable {
    var id: Int64 = 0
    var agentId: Int64 = 0
    var agentName: String = ""
    var model: String = ""
    var input: String = ""
    var output: String = ""
    var tokens: Int = 0
    var duration: Double = 0
    var createdAt: String = ""
}
