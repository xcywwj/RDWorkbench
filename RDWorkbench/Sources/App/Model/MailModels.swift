import Foundation

// MARK: - 邮件模块数据模型
//
// 职责：邮件账户、邮件、草稿、Agent 执行记录、发送队列这几种纯数据结构。
// 位置：Model 层，不依赖数据库 / 网络 / UI；落库在 Data/Store+Mail.swift，UI 与 MailService 只读它们。
// 注意：字段名与 mails / mail_accounts 等表的列一一对应，改字段要同步建表迁移与备份恢复；
//       imapReady / smtpReady 是「能不能收发」的唯一判定，别在 UI 里再写一套判断。

struct MailAccount: Identifiable, Hashable {
    var id: Int64 = 0
    var provider: String = "QQ"          // QQ / 163 / 126 / 腾讯企业邮 / 自定义
    var address: String = ""
    var displayName: String = ""
    var enabled: Int = 1
    var createdAt: String = ""

    // 收信（IMAP）
    var imapHost: String = ""
    var imapPort: Int = 993
    var imapTLS: Int = 1
    var imapUser: String = ""            // 留空＝用邮箱地址
    var imapPass: String = ""            // 授权码

    // 发信（SMTP）
    var smtpHost: String = ""
    var smtpPort: Int = 465
    var smtpTLS: Int = 1
    var smtpUser: String = ""
    var smtpPass: String = ""

    // 同步状态
    var syncLimit: Int = 200
    var lastSync: String = ""
    var lastError: String = ""
    var lastUid: String = ""            // 已同步的最大 UID（增量拉取基准）

    var imapReady: Bool {
        !imapHost.isEmpty && !imapPass.isEmpty && !(imapUser.isEmpty && address.isEmpty)
    }
    var smtpReady: Bool {
        !smtpHost.isEmpty && !smtpPass.isEmpty && !address.isEmpty
    }
    /// 收发都配好才算“已配置”
    var isConfigured: Bool { imapReady && smtpReady }

    var imapAccountUser: String { imapUser.isEmpty ? address : imapUser }
    var smtpAccountUser: String { smtpUser.isEmpty ? address : smtpUser }
}

struct MailItem: Identifiable, Hashable {
    var id: Int64 = 0
    var accountId: Int64 = 0
    var subject: String = ""
    var fromName: String = ""
    var fromAddr: String = ""
    var toAddrs: String = ""
    var mailDate: String = ""
    var body: String = ""
    var folder: String = "收件箱"        // 收件箱 / 已发送 / 草稿 / 废纸篓
    var isRead: Int = 0
    var isStarred: Int = 0
    var label: String = ""              // 工作 / 通知 / 营销 / 告警
    var createdAt: String = ""
    var uid: String = ""                // IMAP UID（去重用）
    var htmlBody: String = ""          // 原始 HTML 正文（阅读页渲染用，空则退回纯文本）
}

struct MailDraft: Identifiable, Hashable {
    var id: Int64 = 0
    var accountId: Int64 = 0
    var toAddr: String = ""
    var subject: String = ""
    var body: String = ""
    var tone: String = "正式"
    var status: String = "草稿"          // 草稿 / 待发送 / 已发送 / 已撤回
    var createdAt: String = ""
}

/// 邮件 Agent 执行记录（卡片上的「执行记录」与底部动态条）
struct MailLog: Identifiable, Hashable {
    var id: Int64 = 0
    var slug: String = ""
    var title: String = ""
    var detail: String = ""
    var createdAt: String = ""
}

/// 发送队列（定时发送 / 撤回）
struct MailOutbox: Identifiable, Hashable {
    var id: Int64 = 0
    var draftId: Int64 = 0
    var toAddr: String = ""
    var subject: String = ""
    var body: String = ""
    var sendAt: String = ""
    var status: String = "待发送"        // 待发送 / 已发送 / 已撤回 / 发送失败
    var createdAt: String = ""
    var accountId: Int64 = 0
}
