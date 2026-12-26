// 侧边导航的模块清单：NavItem 是「工作台有哪些模块」的唯一事实来源。
//
// 分层位置：App 层的外壳静态数据，只描述模块身份（标题 / 图标 / 提示），不持有状态；
// ModulePrefs、侧栏与通知跳转都从这里取模块信息。
// 维护注意：case 顺序即侧栏顺序；title 会进入通知标题与 --modules 输出，改名先看测试断言。

import Foundation

enum NavItem: String, CaseIterable, Identifiable, Hashable {
    case dashboard, hermes, assistant, projects, kb, tasks, ops, mail, talks, candidates, reports, meetings, calendar, git, ai, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "首页"
        case .hermes: return "AI 助手"
        case .assistant: return "总管事"
        case .projects: return "项目管理"
        case .kb: return "知识库"
        case .tasks: return "任务看板"
        case .ops: return "运维中心"
        case .mail: return "邮箱中心"
        case .talks: return "员工沟通"
        case .candidates: return "简历管理"
        case .reports: return "汇报与总结"
        case .meetings: return "会议纪要"
        case .calendar: return "日程日历"
        case .git: return "代码"
        case .ai: return "AI 助手"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .dashboard: return "house"
        case .hermes: return "sparkles"
        case .assistant: return "wand.and.stars"
        case .projects: return "folder"
        case .kb: return "books.vertical"
        case .tasks: return "checkmark.rectangle"
        case .ops: return "server.rack"
        case .mail: return "envelope"
        case .talks: return "bubble.left.and.text.bubble.right"
        case .candidates: return "person.text.rectangle"
        case .reports: return "chart.bar"
        case .meetings: return "mic"
        case .calendar: return "calendar"
        case .git: return "arrow.triangle.branch"
        case .ai: return "sparkles"
        case .settings: return "gearshape"
        }
    }

    /// v3 图标工具坞的线性图标（对应 子页面-视觉稿.html 的 24×24 stroke 1.8 SVG）
    var dockIcon: String {
        switch self {
        case .dashboard: return "house"
        case .hermes: return "lightbulb"
        case .assistant: return "wand.and.stars"
        case .projects: return "folder"
        case .kb: return "books.vertical"
        case .tasks: return "chart.bar"
        case .ops: return "waveform.path.ecg"
        case .mail: return "envelope"
        case .talks: return "bubble.left"
        case .candidates: return "doc.text"
        case .reports: return "chart.bar.xaxis"
        case .meetings: return "note.text"
        case .calendar: return "calendar"
        case .git: return "arrow.triangle.branch"
        case .ai: return "sparkles"
        case .settings: return "gearshape"
        }
    }

    /// 侧栏副标题（设计稿 9.5pt 第二行）
    var hint: String {
        switch self {
        case .dashboard: return "查看事项，一句话办事"
        case .hermes: return "对话 · 工具 · 确认 · 知识库"
        case .assistant: return "首页 AI 助手，一句话办工作"
        case .projects: return "项目档案与进度"
        case .kb: return "项目文档与知识检索"
        case .tasks: return "任务分配与流转"
        case .ops: return "服务器连接与终端运维"
        case .mail: return "三账户统一收件箱"
        case .talks: return "一对一谈话与跟进"
        case .candidates: return "简历筛选与面试流程"
        case .reports: return "日报周报与工作总结"
        case .meetings: return "会议记录与行动项"
        case .calendar: return "月视图与当日安排"
        case .git: return "Git 审阅 · 本机编译 · OpenIDEA"
        case .ai: return "可开关可编辑的 Agent"
        case .settings: return "密码、锁定、数据"
        }
    }

    /// 侧栏分组（顺序即分组顺序）
    var group: String {
        switch self {
        case .dashboard, .hermes, .assistant: return "工作区"
        case .projects, .kb, .tasks, .ops, .git: return "研发"
        case .mail, .talks, .candidates, .reports, .meetings, .calendar: return "协作"
        case .settings, .ai: return "系统"
        }
    }

    /// 页头说明（与设计稿 PAGES 表一致）
    var subtitle: String {
        switch self {
        case .dashboard: return ""
        case .hermes: return "对话 · 工具 · 确认 · 知识库"
        case .assistant: return "首页 AI 助手，一句话办工作"
        case .projects: return "项目档案与进度"
        case .kb: return "项目文档与知识检索"
        case .tasks: return "任务分配与流转"
        case .ops: return "服务器连接与终端运维"
        case .mail: return "三账户统一收件箱"
        case .talks: return "一对一谈话记录与跟进"
        case .candidates: return "简历筛选与面试流程"
        case .reports: return "日报周报与工作总结"
        case .meetings: return "会议记录与行动项"
        case .calendar: return "月视图与当日安排"
        case .git: return "Git 审阅 · 本机编译 · OpenIDEA"
        case .ai: return "可开关可编辑的 Agent"
        case .settings: return "密码、锁定、数据"
        }
    }
}
