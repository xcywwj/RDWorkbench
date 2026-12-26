import Foundation

// MARK: - Store 邮件读写
//
// 职责：邮件相关的全部 SQL 读写（reloadMail + 账户 / 邮件 / 草稿 / 发件箱 / 执行日志的增删改查）。
// 位置：Data 层 extension Store；写完库统一 reloadMail() 刷新 @Published 缓存，UI 只读 store.mails 等。
// 注意：授权码必须 SecretVault.seal/open 后再进库；SQL 列顺序、默认值、排序都是既有行为，别顺手优化；
//       reloadMail 在 Store.init 里被调用，改名或删除会导致启动即崩。

extension Store {

    func reloadMail() {
        // 在线模式：邮件与账户都来自服务端快照，不读本地 SQLite（本地只做离线缓存）
        if RemoteBridge.shared.isOnline { return }
        // 已配置（填了地址+授权码）的账户置顶，未配置的沉底
        mailAccounts = DB.shared.query("""
            SELECT * FROM mail_accounts
            ORDER BY CASE WHEN address<>'' AND imap_pass<>'' THEN 0 ELSE 1 END, id
            """).map { r in
            MailAccount(id: Int64(r["id"] ?? "0") ?? 0, provider: r["provider"] ?? "QQ",
                        address: r["address"] ?? "", displayName: r["display_name"] ?? "",
                        enabled: Int(r["enabled"] ?? "1") ?? 1, createdAt: r["created_at"] ?? "",
                        imapHost: r["imap_host"] ?? "", imapPort: Int(r["imap_port"] ?? "993") ?? 993,
                        imapTLS: Int(r["imap_tls"] ?? "1") ?? 1, imapUser: r["imap_user"] ?? "",
                        imapPass: SecretVault.open(r["imap_pass"] ?? ""),
                        smtpHost: r["smtp_host"] ?? "", smtpPort: Int(r["smtp_port"] ?? "465") ?? 465,
                        smtpTLS: Int(r["smtp_tls"] ?? "1") ?? 1, smtpUser: r["smtp_user"] ?? "",
                        smtpPass: SecretVault.open(r["smtp_pass"] ?? ""),
                        syncLimit: Int(r["sync_limit"] ?? "200") ?? 200,
                        lastSync: r["last_sync"] ?? "", lastError: r["last_error"] ?? "",
                        lastUid: r["last_uid"] ?? "")
        }
        mails = DB.shared.query("SELECT * FROM mails ORDER BY mail_date DESC, id DESC").map { r in
            MailItem(id: Int64(r["id"] ?? "0") ?? 0, accountId: Int64(r["account_id"] ?? "0") ?? 0,
                     subject: r["subject"] ?? "", fromName: r["from_name"] ?? "", fromAddr: r["from_addr"] ?? "",
                     toAddrs: r["to_addrs"] ?? "", mailDate: r["mail_date"] ?? "", body: r["body"] ?? "",
                     folder: r["folder"] ?? "收件箱", isRead: Int(r["is_read"] ?? "0") ?? 0,
                     isStarred: Int(r["is_starred"] ?? "0") ?? 0, label: r["label"] ?? "",
                     createdAt: r["created_at"] ?? "", uid: r["uid"] ?? "", htmlBody: r["html_body"] ?? "")
        }
        mailDrafts = DB.shared.query("SELECT * FROM mail_drafts ORDER BY id DESC").map { r in
            MailDraft(id: Int64(r["id"] ?? "0") ?? 0, accountId: Int64(r["account_id"] ?? "0") ?? 0,
                      toAddr: r["to_addr"] ?? "", subject: r["subject"] ?? "", body: r["body"] ?? "",
                      tone: r["tone"] ?? "正式", status: r["status"] ?? "草稿", createdAt: r["created_at"] ?? "")
        }
        mailLogs = DB.shared.query("SELECT * FROM mail_logs ORDER BY id DESC LIMIT 100").map { r in
            MailLog(id: Int64(r["id"] ?? "0") ?? 0, slug: r["slug"] ?? "", title: r["title"] ?? "",
                    detail: r["detail"] ?? "", createdAt: r["created_at"] ?? "")
        }
        mailOutbox = DB.shared.query("SELECT * FROM mail_outbox ORDER BY send_at").map { r in
            MailOutbox(id: Int64(r["id"] ?? "0") ?? 0, draftId: Int64(r["draft_id"] ?? "0") ?? 0,
                       toAddr: r["to_addr"] ?? "", subject: r["subject"] ?? "", body: r["body"] ?? "",
                       sendAt: r["send_at"] ?? "", status: r["status"] ?? "待发送", createdAt: r["created_at"] ?? "",
                       accountId: Int64(r["account_id"] ?? "0") ?? 0)
        }
    }

    // accounts
    func saveMailAccount(_ a: MailAccount) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.saveMailAccount(a)); return
        }
        // 授权码只加密后落库（库里不出现明文 IMAP/SMTP 密码）
        let imapPass = SecretVault.seal(a.imapPass), smtpPass = SecretVault.seal(a.smtpPass)
        let values: [Any?] = [a.provider, a.address, a.displayName, a.enabled,
                              a.imapHost, a.imapPort, a.imapTLS, a.imapUser, imapPass,
                              a.smtpHost, a.smtpPort, a.smtpTLS, a.smtpUser, smtpPass,
                              a.syncLimit]
        if a.id == 0 {
            DB.shared.run("""
            INSERT INTO mail_accounts(provider,address,display_name,enabled,
                imap_host,imap_port,imap_tls,imap_user,imap_pass,
                smtp_host,smtp_port,smtp_tls,smtp_user,smtp_pass,sync_limit,created_at)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, values + [DateUtil.now()])
        } else {
            DB.shared.run("""
            UPDATE mail_accounts SET provider=?,address=?,display_name=?,enabled=?,
                imap_host=?,imap_port=?,imap_tls=?,imap_user=?,imap_pass=?,
                smtp_host=?,smtp_port=?,smtp_tls=?,smtp_user=?,smtp_pass=?,sync_limit=?
            WHERE id=?
            """, values + [a.id])
        }
        reloadMail()
    }

    /// 同步结果回写（成功传空串）
    func markAccountSync(_ id: Int64, error: String) {
        if error.isEmpty {
            DB.shared.run("UPDATE mail_accounts SET last_sync=?, last_error='' WHERE id=?", [DateUtil.now(), id])
        } else {
            DB.shared.run("UPDATE mail_accounts SET last_error=? WHERE id=?", [error, id])
        }
        reloadMail()
    }

    /// 记录已同步的最大 UID，作为下次增量拉取的基准
    func markAccountUid(_ id: Int64, uid: String) {
        DB.shared.run("UPDATE mail_accounts SET last_uid=? WHERE id=?", [uid, id])
        reloadMail()
    }

    /// 重置所有账户的 UID 基准（重建同步窗口用：重拉最近 N 封补齐老数据，不重复入库）
    func resetMailUidBase() {
        DB.shared.run("UPDATE mail_accounts SET last_uid=''")
        reloadMail()
    }

    /// 服务端已读 → 本地跟着标记（只从“未读”改“已读”，不反向覆盖手动操作）
    func markReadByUid(accountId: Int64, uid: String) {
        guard !uid.isEmpty else { return }
        DB.shared.run("UPDATE mails SET is_read=1 WHERE account_id=? AND uid=? AND is_read=0", [accountId, uid])
    }

    func mailExists(accountId: Int64, uid: String) -> Bool {
        guard !uid.isEmpty else { return false }
        return !DB.shared.query("SELECT id FROM mails WHERE account_id=? AND uid=? LIMIT 1", [accountId, uid]).isEmpty
    }

    var configuredAccounts: [MailAccount] { mailAccounts.filter { $0.isConfigured && $0.enabled == 1 } }

    func account(_ id: Int64) -> MailAccount? { mailAccounts.first { $0.id == id } }

    /// 删除账户配置但保留已同步的邮件（历史不清理，AI 仍可查阅）
    func deleteMailAccount(_ id: Int64) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.deleteMailAccount(id)); return
        }
        DB.shared.run("DELETE FROM mail_accounts WHERE id=?", [id])
        reloadMail()
    }

    func accountName(_ id: Int64) -> String {
        mailAccounts.first { $0.id == id }?.address ?? "未绑定账户"
    }

    /// 已入库的老邮件回填 HTML 正文（重新同步时补齐，只补空的不覆盖）
    func backfillMailHtml(accountId: Int64, uid: String, html: String) {
        guard !uid.isEmpty, !html.isEmpty else { return }
        let hit = DB.shared.query("SELECT id FROM mails WHERE account_id=? AND uid=? AND (html_body IS NULL OR html_body='') LIMIT 1", [accountId, uid])
        guard let id = hit.first?["id"] else { return }
        DB.shared.run("UPDATE mails SET html_body=? WHERE id=?", [html, id])
        reloadMail()
    }

    // mails
    @discardableResult
    func saveMail(_ m: MailItem) -> Int64 {
        var mail = m
        if mail.label.isEmpty {
            mail.label = MailRules.classify(subject: mail.subject, from: mail.fromAddr, body: mail.body)
        }
        let now = DateUtil.now()
        if mail.id == 0 {
            let id = DB.shared.run("INSERT INTO mails(account_id,subject,from_name,from_addr,to_addrs,mail_date,body,html_body,folder,is_read,is_starred,label,created_at,uid) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                                   [mail.accountId, mail.subject, mail.fromName, mail.fromAddr, mail.toAddrs,
                                    mail.mailDate, mail.body, mail.htmlBody, mail.folder, mail.isRead, mail.isStarred, mail.label, now, mail.uid])
            reloadMail()
            return id
        }
        DB.shared.run("UPDATE mails SET account_id=?,subject=?,from_name=?,from_addr=?,to_addrs=?,mail_date=?,body=?,html_body=?,folder=?,is_read=?,is_starred=?,label=?,uid=? WHERE id=?",
                      [mail.accountId, mail.subject, mail.fromName, mail.fromAddr, mail.toAddrs, mail.mailDate,
                       mail.body, mail.htmlBody, mail.folder, mail.isRead, mail.isStarred, mail.label, mail.uid, mail.id])
        reloadMail()
        return mail.id
    }

    func deleteMail(_ id: Int64) {
        DB.shared.run("DELETE FROM mails WHERE id=?", [id])
        reloadMail()
    }

    func setMailRead(_ id: Int64, _ read: Bool) {
        // 在线模式：写服务端，同时改内存快照让列表立刻变已读
        if RemoteBridge.shared.isOnline {
            if read { RemoteBridge.shared.writer?(.setMailRead(id, true)) }
            if let i = mails.firstIndex(where: { $0.id == id }) {
                mails[i].isRead = read ? 1 : 0
            }
            return
        }
        DB.shared.run("UPDATE mails SET is_read=? WHERE id=?", [read ? 1 : 0, id])
        reloadMail()
    }

    func setMailLabel(_ id: Int64, _ label: String) {
        DB.shared.run("UPDATE mails SET label=? WHERE id=?", [label, id])
        reloadMail()
    }

    func toggleMailStar(_ id: Int64) {
        DB.shared.run("UPDATE mails SET is_starred = CASE is_starred WHEN 1 THEN 0 ELSE 1 END WHERE id=?", [id])
        reloadMail()
    }

    /// 批量重跑分类（规则引擎，本地即时）
    @discardableResult
    func reclassifyAllMails() -> Int {
        var changed = 0
        for m in mails {
            let label = MailRules.classify(subject: m.subject, from: m.fromAddr, body: m.body)
            if label != m.label {
                DB.shared.run("UPDATE mails SET label=? WHERE id=?", [label, m.id])
                changed += 1
            }
        }
        if changed > 0 { reloadMail() }
        return changed
    }

    // drafts
    @discardableResult
    func saveMailDraft(_ d: MailDraft) -> Int64 {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.saveMailDraft(d)); return d.id }
        if d.id == 0 {
            let id = DB.shared.run("INSERT INTO mail_drafts(account_id,to_addr,subject,body,tone,status,created_at) VALUES(?,?,?,?,?,?,?)",
                                   [d.accountId, d.toAddr, d.subject, d.body, d.tone, d.status, DateUtil.now()])
            reloadMail()
            return id
        }
        DB.shared.run("UPDATE mail_drafts SET account_id=?,to_addr=?,subject=?,body=?,tone=?,status=? WHERE id=?",
                      [d.accountId, d.toAddr, d.subject, d.body, d.tone, d.status, d.id])
        reloadMail()
        return d.id
    }

    func deleteMailDraft(_ id: Int64) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.deleteMailDraft(id)); return }
        DB.shared.run("DELETE FROM mail_drafts WHERE id=?", [id])
        reloadMail()
    }

    // logs
    func addMailLog(slug: String, title: String, detail: String) {
        DB.shared.run("INSERT INTO mail_logs(slug,title,detail,created_at) VALUES(?,?,?,?)",
                      [slug, title, detail, DateUtil.now()])
        reloadMail()
    }

    func lastMailLog(slug: String) -> MailLog? {
        mailLogs.first { $0.slug == slug }
    }

    // outbox
    @discardableResult
    func saveOutbox(_ o: MailOutbox) -> Int64 {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.saveMailOutbox(o)); return o.id }
        if o.id == 0 {
            let id = DB.shared.run("INSERT INTO mail_outbox(draft_id,account_id,to_addr,subject,body,send_at,status,created_at) VALUES(?,?,?,?,?,?,?,?)",
                                   [o.draftId, o.accountId, o.toAddr, o.subject, o.body, o.sendAt, o.status, DateUtil.now()])
            reloadMail()
            return id
        }
        DB.shared.run("UPDATE mail_outbox SET send_at=?,status=? WHERE id=?", [o.sendAt, o.status, o.id])
        reloadMail()
        return o.id
    }

    func setOutboxStatus(_ id: Int64, _ status: String) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.setMailOutboxStatus(id, status)); return }
        DB.shared.run("UPDATE mail_outbox SET status=? WHERE id=?", [status, id])
        reloadMail()
    }
}
