import Foundation

// 服务端业务 DTO（字段可缺省用可选，避免服务端加字段时客户端解码失败）。

struct RemotePage<T: Decodable>: Decodable {
    let items: [T]
    let total: Int
    let page: Int
    let size: Int
}

struct RemoteProject: Decodable {
    let id: Int64
    let name: String
    let summary: String?
    let status: String?
    let owner: String?
    let progress: Int?
    let startDate: String?
    let dueDate: String?
    let risk: String?
    let repoIds: String?
    let createdAt: String?
    let updatedAt: String?
    let version: Int64?
}

struct RemoteTask: Decodable {
    let id: Int64
    let projectId: Int64?
    let title: String
    let detail: String?
    let assignee: String?
    let status: String?
    let priority: String?
    let dueDate: String?
    let sort: Int?
    let createdAt: String?
    let updatedAt: String?
    let version: Int64?
}

struct RemoteMember: Decodable {
    let id: Int64
    let name: String
    let role: String?
    let email: String?
    let status: String?
    let load: Int?
    let note: String?
    let createdAt: String?
}

struct RemoteReport: Decodable {
    let id: Int64
    let memberId: Int64?
    let kind: String?
    let title: String?
    let content: String?
    let reportDate: String?
    let createdAt: String?
}

struct RemoteMeeting: Decodable {
    let id: Int64
    let title: String?
    let meetDate: String?
    let attendees: String?
    let minutes: String?
    let createdAt: String?
}

struct RemoteEvent: Decodable {
    let id: Int64
    let title: String?
    let startAt: String?
    let endAt: String?
    let type: String?
    let place: String?
    let note: String?
    let createdAt: String?
}

struct RemoteTalk: Decodable {
    let id: Int64
    let memberId: Int64?
    let title: String?
    let content: String?
    let talkDate: String?
    let updatedAt: String?
}

struct RemoteCandidate: Decodable {
    let id: Int64
    let name: String
    let position: String?
    let phone: String?
    let email: String?
    let source: String?
    let status: String?
    let years: String?
    let expect: String?
    let rating: Int?
    let tags: String?
    let resumeText: String?
    let note: String?
    let aiReport: String?
    let interviewAt: String?
}

struct RemoteJob: Decodable {
    let id: Int64
    let title: String?
    let dept: String?
    let level: String?
    let headcount: Int?
    let location: String?
    let salary: String?
    let status: String?
    let jd: String?
}

struct RemoteMailAccount: Decodable {
    let id: Int64
    let provider: String?
    let address: String?
    let displayName: String?
    let enabled: Int?
    let imapHost: String?
    let imapPort: Int?
    let imapTls: Int?
    let imapUser: String?
    let hasImapPass: Bool?
    let smtpHost: String?
    let smtpPort: Int?
    let smtpTls: Int?
    let smtpUser: String?
    let hasSmtpPass: Bool?
    let syncLimit: Int?
    let lastSync: String?
    let lastError: String?
}

struct RemoteMail: Decodable {
    let id: Int64
    let accountId: Int64?
    let subject: String?
    let fromName: String?
    let fromAddr: String?
    let toAddrs: String?
    let mailDate: String?
    let body: String?
    let htmlBody: String?
    let folder: String?
    let isRead: Int?
    let isStarred: Int?
    let label: String?
}

struct RemoteMailDraft: Decodable {
    let id: Int64
    let accountId: Int64?
    let toAddr: String?
    let subject: String?
    let body: String?
    let tone: String?
    let status: String?
    let createdAt: String?
}

struct RemoteMailOutbox: Decodable {
    let id: Int64
    let draftId: Int64?
    let accountId: Int64?
    let toAddr: String?
    let subject: String?
    let body: String?
    let sendAt: String?
    let status: String?
    let createdAt: String?
}

struct RemoteSkill: Decodable, Identifiable {
    let id: Int64
    let slug: String?
    let name: String?
    let summary: String?
    let whenToUse: String?
    let steps: String?
    let source: String?
    let enabled: Int?
    let uses: Int?
    let scope: String?
    let tools: String?
    let allowLocal: Int?
    let template: String?
    let createdAt: String?
    let updatedAt: String?
}

struct RemoteConfirmation: Decodable {
    let id: Int64
    let toolName: String
    let status: String
    let result: String
    /// 回执对象："task" 时 resultId 是任务 id（确认卡「打开任务」用）
    let resultRef: String?
    let resultId: Int64?
}

struct RemoteAgentEvent {
    let name: String
    let payload: [String: Any]
}

/// 一次完整拉取的业务快照，供 Store 覆盖 @Published 列表用。
struct RemoteSnapshot {
    let projects: [RemoteProject]
    var tasks: [RemoteTask]
    let members: [RemoteMember]
    let reports: [RemoteReport]
    let meetings: [RemoteMeeting]
    let events: [RemoteEvent]
    let talks: [RemoteTalk]
    let candidates: [RemoteCandidate]
    let jobs: [RemoteJob]
    let mailAccounts: [RemoteMailAccount]
    let mails: [RemoteMail]
    let mailDrafts: [RemoteMailDraft]
    let mailOutbox: [RemoteMailOutbox]
    let skills: [RemoteSkill]
    let fetchedAt: Date
}

struct RemoteKbDocument: Decodable, Identifiable {
    let id: Int64
    let title: String?
    let kind: String?
    let projectId: Int64?
    let fileName: String?
    let mime: String?
    let fileSize: Int64?
    let contentType: String?
    let content: String?
    let updatedAt: String?
}
