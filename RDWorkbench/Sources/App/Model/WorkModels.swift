// 工作协同域的数据模型：成员、项目、任务、汇报、会议、日程。
//
// 这些 struct 都是「数据库一行的镜像」：字段与表列一一对应，默认值就是新建时的初值，
// 不在这里做校验或业务判断，读写都交给 Store+Work。改字段名时记得同步 Schema.swift 的建表语句。
//
// TaskStatus 是任务状态口径的唯一来源（看板列 / 表单 / 管家动作都读它），改 value 会全站生效。
//
import Foundation

struct Member: Identifiable, Hashable {
    var id: Int64 = 0
    var name: String = ""
    var role: String = ""
    var email: String = ""
    var status: String = "在岗"
    var load: Int = 0
    var note: String = ""
    var createdAt: String = ""
}

struct Project: Identifiable, Hashable {
    var id: Int64 = 0
    var name: String = ""
    var summary: String = ""
    var status: String = "进行中"
    var owner: String = ""
    var progress: Int = 0
    var startDate: String = ""
    var dueDate: String = ""
    var risk: String = ""
    /// 关联的 Git 仓库 id，逗号分隔（日报/总结/任务联动取提交用）
    var repoIds: String = ""
    var createdAt: String = ""
    var updatedAt: String = ""

    var repoIdList: [Int64] {
        repoIds.split(separator: ",").compactMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
    }
}

/// 任务状态全集（看板列 / 表单 / 管家动作校验共用，改这里就能全站生效）
enum TaskStatus {
    static let all = ["待办", "进行中", "待评审", "延后处理", "已完成", "废弃任务"]
    /// 仍算「在办」（统计未完成、到期提醒用）
    static let open = ["待办", "进行中", "待评审", "延后处理"]
}

struct TaskItem: Identifiable, Hashable {
    var id: Int64 = 0
    var projectId: Int64 = 0
    var title: String = ""
    var detail: String = ""
    var assignee: String = ""
    var status: String = "待办"
    var priority: String = "中"
    var dueDate: String = ""
    var sort: Int = 0
    var createdAt: String = ""
    var updatedAt: String = ""
}

struct ReportItem: Identifiable, Hashable {
    var id: Int64 = 0
    var memberId: Int64 = 0
    var kind: String = "日报"
    var title: String = ""
    var content: String = ""
    var reportDate: String = ""
    var createdAt: String = ""
}

struct MeetingItem: Identifiable, Hashable {
    var id: Int64 = 0
    var title: String = ""
    var meetDate: String = ""
    var attendees: String = ""
    var minutes: String = ""
    var createdAt: String = ""
}

struct EventItem: Identifiable, Hashable {
    var id: Int64 = 0
    var title: String = ""
    var startAt: String = ""
    var endAt: String = ""
    var type: String = "会议"
    var place: String = ""
    var note: String = ""
    var createdAt: String = ""
}
