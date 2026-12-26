import Foundation

// 本地 Store 与远程会话之间的桥：
// RemoteSession（主线程）写入快照，Store.reload() 只从服务端快照取业务数据。
// 用普通类 + @unchecked Sendable，读写都发生在主线程，避免把整个 Store 标成 @MainActor。

/// 在线模式下由 Store 发出的写操作，交给 RemoteSession 异步执行。
enum RemoteWriteOp {
    case saveProject(Project)
    case deleteProject(Int64)
    case saveTask(TaskItem)
    case deleteTask(Int64)
    case setTaskStatus(Int64, String)
    case saveReport(ReportItem)
    case deleteReport(Int64)
    case saveMeeting(MeetingItem)
    case deleteMeeting(Int64)
    case saveEvent(EventItem)
    case deleteEvent(Int64)
    case saveTalk(TalkItem)
    case deleteTalk(Int64)
    case saveMailAccount(MailAccount)
    case deleteMailAccount(Int64)
    case saveMailDraft(MailDraft)
    case deleteMailDraft(Int64)
    case saveMailOutbox(MailOutbox)
    case setMailOutboxStatus(Int64, String)
    case setMailRead(Int64, Bool)
    case saveSkill(StewardSkill)
    case deleteSkill(Int64)
}

final class RemoteBridge: @unchecked Sendable {
    static let shared = RemoteBridge()
    private init() {}

    /// RemoteSession 登录后设置；nil 表示没有在线写能力。
    var writer: ((RemoteWriteOp) -> Void)?
    /// 写操作后拉一次快照（乐观更新之外再校准一次，新记录拿到服务端 id）
    var refresh: (() async -> Void)?
    /// 等待服务端确认的项目保存（新建/编辑弹窗用）：成功返回 nil，失败返回可读原因
    var saveProjectAwait: ((Project) async -> String?)?
    var saveTaskAwait: ((TaskItem, Int64?) async -> String?)?

    /// 只支持在线：服务端快照是唯一业务数据源（历史本地模式已移除）
    var mode: String = "online"
    var snapshot: RemoteSnapshot?

    /// 只看模式：刚启动快照还没拉回来时，界面也应该显示「服务端」而不是「本地」
    var isOnline: Bool { mode == "online" }

    func clear() {
        snapshot = nil
        refresh = nil
        saveProjectAwait = nil
        saveTaskAwait = nil
    }
}

extension Notification.Name {
    /// 模式切换或快照更新后发出，Store 监听后 reload()
    static let wbRemoteChanged = Notification.Name("wb.remote.changed")
    /// 设置项变更（DB.metaSet 发出），用于增量推送服务端
    static let wbSettingChanged = Notification.Name("wb.setting.changed")
}
