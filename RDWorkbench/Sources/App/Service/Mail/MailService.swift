import Foundation

// MARK: - 邮件服务（服务商预设 + 同步 / 自检 / 发信）
//
// 职责：MailPresets 提供各服务商的服务器与授权码指引；MailService 负责连接自检、IMAP 同步入库、
//       SMTP 发信与定时队列发送，是邮件模块所有网络动作的唯一入口。
// 位置：Service/Mail 服务层；向上被 UI / 调度器 / AppShell 自检调用，向下用 MailIMAP / MailSMTP / MailMime。
// 注意：同步必须「首次拉最近 N 封、之后按 UID 增量」并去重，重复入库会让简报 / 统计虚高；
//       授权码错误要和网络错误分开提示（isAuthFailure），否则用户会一直去改端口。

struct MailPreset {
    let provider: String
    let name: String
    let imapHost: String
    let imapPort: Int
    let smtpHost: String
    let smtpPort: Int
    /// 密码字段该叫什么：QQ/163/126 叫授权码，阿里/腾讯企业邮叫登录密码或客户端安全密码
    let passLabel: String
    /// 密码框占位文案
    let passPlaceholder: String
    /// 密码怎么拿到
    let authHint: String
    /// 登录失败时的排查步骤（一条一行）
    let authAdvice: [String]
    /// 网页端设置入口，空则不出按钮
    let setupURL: String
}

enum MailPresets {
    static let all: [MailPreset] = [
        MailPreset(provider: "QQ", name: "QQ 邮箱",
                   imapHost: "imap.qq.com", imapPort: 993,
                   smtpHost: "smtp.qq.com", smtpPort: 465,
                   passLabel: "授权码", passPlaceholder: "16 位授权码（不是 QQ 密码）",
                   authHint: "QQ 邮箱网页版 → 设置 → 账号 → 开启 IMAP/SMTP 服务 → 生成授权码",
                   authAdvice: ["先在 QQ 邮箱网页端「设置 → 账号」开启 IMAP/SMTP 服务",
                                "密码填生成的 16 位授权码，不是 QQ 登录密码",
                                "开启过「独立密码」的账号，授权码要重新生成"],
                   setupURL: "https://mail.qq.com"),
        MailPreset(provider: "163", name: "163 邮箱",
                   imapHost: "imap.163.com", imapPort: 993,
                   smtpHost: "smtp.163.com", smtpPort: 465,
                   passLabel: "授权码", passPlaceholder: "客户端授权码（不是登录密码）",
                   authHint: "163 邮箱网页版 → 设置 → POP3/SMTP/IMAP → 开启 IMAP → 新增授权码",
                   authAdvice: ["必须先在网页端开启 IMAP 服务，并勾选「IMAP/SMTP 服务」",
                                "密码填「新增授权码」生成的那串，不是登录密码",
                                "163 会拦截陌生的客户端，网页端「登录设备管理」里可查拦截记录"],
                   setupURL: "https://mail.163.com"),
        MailPreset(provider: "126", name: "126 邮箱",
                   imapHost: "imap.126.com", imapPort: 993,
                   smtpHost: "smtp.126.com", smtpPort: 465,
                   passLabel: "授权码", passPlaceholder: "客户端授权码（不是登录密码）",
                   authHint: "126 邮箱网页版 → 设置 → POP3/SMTP/IMAP → 开启 IMAP → 新增授权码",
                   authAdvice: ["必须先在网页端开启 IMAP 服务，并勾选「IMAP/SMTP 服务」",
                                "密码填「新增授权码」生成的那串，不是登录密码",
                                "126 会拦截陌生的客户端，网页端「登录设备管理」里可查拦截记录"],
                   setupURL: "https://mail.126.com"),
        MailPreset(provider: "腾讯企业邮", name: "腾讯企业邮",
                   imapHost: "imap.exmail.qq.com", imapPort: 993,
                   smtpHost: "smtp.exmail.qq.com", smtpPort: 465,
                   passLabel: "密码", passPlaceholder: "登录密码，或客户端专用密码",
                   authHint: "企业邮管理后台 → 成员账号 → 客户端专用密码（开了「安全登录」就必须用专用密码）",
                   authAdvice: ["登录名要写完整邮箱地址，不能只写 @ 前面那段",
                                "管理员若开启了「安全登录」，必须用客户端专用密码登录",
                                "管理后台确认该账号允许使用 IMAP / SMTP"],
                   setupURL: "https://exmail.qq.com"),
        MailPreset(provider: "阿里企业邮", name: "阿里企业邮",
                   imapHost: "imap.qiye.aliyun.com", imapPort: 993,
                   smtpHost: "smtp.qiye.aliyun.com", smtpPort: 465,
                   passLabel: "密码", passPlaceholder: "登录密码；开了安全密码则填 16 位安全密码",
                   authHint: "阿里邮箱网页端 → 设置 → 账户与安全 → 三方客户端登录安全管理 → 生成 16 位安全密码",
                   authAdvice: ["阿里邮箱默认可能禁止三方客户端：管理员后台「安全管理 → 账号安全 → 访问策略」关掉黑名单策略，5 分钟后生效",
                                "管理员若开了「强制三方客户端安全密码」，网页登录密码在客户端直接失效，必须用网页端生成的 16 位安全密码",
                                "网页端「设置 → 账户与安全 → 账户安全」里确认「三方客户端安全密码」已生成并填了设备名",
                                "管理员后台「组织与用户 → 员工账号 → 功能权限」确认该账号的 IMAP/SMTP 服务已开启"],
                   setupURL: "https://qiye.aliyun.com"),
        MailPreset(provider: "自定义", name: "自定义邮箱",
                   imapHost: "", imapPort: 993,
                   smtpHost: "", smtpPort: 465,
                   passLabel: "密码", passPlaceholder: "登录密码或专用密码",
                   authHint: "自建/其他服务商：填 IMAP 与 SMTP 地址；SSL 一般 993 / 465，明文 143 / 25",
                   authAdvice: ["确认服务端允许外部客户端（IMAP / SMTP AUTH）",
                                "登录名一般要写完整邮箱地址",
                                "密码含特殊符号时，确认没把空格一起粘贴进去"],
                   setupURL: "")
    ]

    static func of(_ provider: String) -> MailPreset? { all.first { $0.provider == provider } }
    static var providers: [String] { all.map { $0.provider } }
}

// MARK: - 邮件收发服务（同步 / 自检 / 发信）

@MainActor
enum MailService {

    struct CheckLine: Identifiable {
        let id = UUID()
        let ok: Bool
        let text: String
        /// 排查建议（不是失败项，用弱化成灰的行展示）
        var isHint: Bool = false
    }

    static func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    /// 登录被拒时按服务商给出排查步骤（协议层只会返回 NO LOGIN failed，分不清密码错还是策略拦截）
    static func advice(for a: MailAccount) -> [String] {
        MailPresets.of(a.provider)?.authAdvice ?? MailPresets.of("自定义")!.authAdvice
    }

    static func isAuthFailure(_ error: Error) -> Bool {
        if case MailNetError.auth = error { return true }
        guard case MailNetError.protocolError(let m) = error else { return false }
        let low = m.lowercased()
        return low.contains("login failed") || low.contains("authentication") || low.contains("auth")
    }

    static func splitAddresses(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",;，； \n\t"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains("@") }
    }

    /// 没有 UID 的邮件用内容指纹去重，避免重复同步
    static func fingerprint(subject: String, from: String, date: String) -> String {
        // DJB2 足够：这里只要「同内容同键」的去重标识，不要求抗碰撞/加密强度，省掉 CryptoKit 依赖
        var hash: UInt64 = 5381
        for b in "\(subject)|\(from)|\(date)".utf8 {
            hash = (hash &* 33) &+ UInt64(b)
        }
        return "h\(String(hash, radix: 16))"
    }

    // MARK: 连接自检

    static func test(_ a: MailAccount) async -> [CheckLine] {
        var out: [CheckLine] = []
        guard a.imapReady else {
            return [CheckLine(ok: false, text: "IMAP 未配全：服务器地址 / 邮箱地址 / 密码都要有")]
        }
        guard let imap = try? IMAPClient(host: a.imapHost, port: UInt16(a.imapPort), useTLS: a.imapTLS == 1) else {
            return [CheckLine(ok: false, text: "IMAP 地址无效：\(a.imapHost)")]
        }
        do {
            try await imap.connect()
            out.append(CheckLine(ok: true, text: "IMAP 已连通 \(a.imapHost):\(a.imapPort)（TLS \(a.imapTLS == 1 ? "开" : "关")）"))
            try await imap.login(user: a.imapAccountUser, pass: a.imapPass)
            out.append(CheckLine(ok: true, text: "IMAP 登录成功：\(a.imapAccountUser)"))
            let total = try await imap.selectInbox()
            out.append(CheckLine(ok: true, text: "收件箱可读，共 \(total) 封"))
            await imap.logout()
        } catch {
            imap.close()
            out.append(CheckLine(ok: false, text: "收信失败：" + message(error)))
            if isAuthFailure(error) {
                out.append(CheckLine(ok: false, text: "服务器拒绝了登录，按下面几条逐项核对（\(a.provider)）：", isHint: true))
                for (i, s) in advice(for: a).enumerated() {
                    out.append(CheckLine(ok: false, text: "\(i + 1). \(s)", isHint: true))
                }
            }
            return out
        }

        guard a.smtpReady else {
            out.append(CheckLine(ok: false, text: "SMTP 未配全：服务器地址 / 邮箱地址 / 密码"))
            return out
        }
        guard let smtp = try? SMTPClient(host: a.smtpHost, port: UInt16(a.smtpPort), useTLS: a.smtpTLS == 1) else {
            out.append(CheckLine(ok: false, text: "SMTP 地址无效：\(a.smtpHost)"))
            return out
        }
        do {
            try await smtp.verifyLogin(user: a.smtpAccountUser, pass: a.smtpPass)
            out.append(CheckLine(ok: true, text: "SMTP 登录成功，可直接发信（\(a.smtpHost):\(a.smtpPort)）"))
        } catch {
            smtp.close()
            out.append(CheckLine(ok: false, text: "发信通道失败：" + message(error)))
            if isAuthFailure(error) {
                out.append(CheckLine(ok: false, text: "SMTP 与 IMAP 用的是同一个密码，先按上面几条修好收信，再回来测发信。", isHint: true))
            }
        }
        return out
    }

    // MARK: 同步

    @discardableResult
    static func sync(_ account: MailAccount, limit: Int? = nil, store: Store) async throws -> Int {
        guard account.imapReady else {
            throw MailNetError.auth("账户「\(account.displayName)」还没配好 IMAP")
        }
        let client = try IMAPClient(host: account.imapHost, port: UInt16(account.imapPort), useTLS: account.imapTLS == 1)
        do {
            try await client.connect()
            try await client.login(user: account.imapAccountUser, pass: account.imapPass)

            // 首次（无 UID 基准）拉最近 N 封；之后只拉 UID 更大的新邮件，本地历史永久保留
            let hasBase = (Int(account.lastUid) ?? 0) > 0
            let fetched = hasBase
                ? try await client.fetchSince(uid: account.lastUid)
                : try await client.fetchRecent(limit: limit ?? account.syncLimit)

            var inserted = 0
            var maxUid = Int(account.lastUid) ?? 0
            for f in fetched where !f.raw.isEmpty {
                if let u = Int(f.uid), u > maxUid { maxUid = u }
                let parsed = MailMime.parse(f.raw)
                let key = f.uid.isEmpty ? fingerprint(subject: parsed.subject, from: parsed.fromAddr, date: parsed.date) : f.uid
                if store.mailExists(accountId: account.id, uid: key) {
                    // 已存在：服务端已读则同步已读状态；老邮件补齐 HTML 正文
                    if f.seen { store.markReadByUid(accountId: account.id, uid: key) }
                    store.backfillMailHtml(accountId: account.id, uid: key, html: parsed.htmlBody)
                    continue
                }
                var item = MailItem(accountId: account.id, subject: parsed.subject, fromName: parsed.fromName,
                                    fromAddr: parsed.fromAddr, toAddrs: parsed.toAddrs,
                                    mailDate: parsed.date, body: parsed.body, folder: "收件箱",
                                    isRead: f.seen ? 1 : 0, isStarred: 0, label: "")
                item.uid = key
                item.htmlBody = parsed.htmlBody
                item.label = MailRules.classify(subject: item.subject, from: item.fromAddr, body: item.body)
                _ = store.saveMail(item)
                inserted += 1
            }
            await client.logout()
            if maxUid > 0 { store.markAccountUid(account.id, uid: String(maxUid)) }
            store.markAccountSync(account.id, error: "")
            if inserted > 0 {
                store.addMailLog(slug: "mail-sync", title: "同步 \(inserted) 封新邮件",
                                 detail: "\(account.displayName) · 本次检查 \(fetched.count) 封")
            }
            return inserted
        } catch {
            client.close()
            store.markAccountSync(account.id, error: message(error))
            throw error
        }
    }

    /// 同步所有已配置账户
    static func syncAll(store: Store) async -> (accounts: Int, newMails: Int, errors: [String]) {
        let targets = store.configuredAccounts
        var newMails = 0
        var errors: [String] = []
        for a in targets {
            do {
                newMails += try await sync(a, store: store)
            } catch {
                errors.append("\(a.displayName)：\(message(error))")
            }
        }
        DB.shared.metaSet("mail_auto_sync_at", DateUtil.now())
        return (targets.count, newMails, errors)
    }

    /// 打开邮箱页后静默同步（10 分钟内不重复拉）
    static func autoSyncIfNeeded(store: Store) async {
        guard !store.configuredAccounts.isEmpty else { return }
        if let last = DB.shared.metaGet("mail_auto_sync_at"), let d = DateUtil.parse(last),
           Date().timeIntervalSince(d) < 600 { return }
        _ = await syncAll(store: store)
        await sendDueOutbox(store: store)
    }

    // MARK: 发信

    static func send(account: MailAccount, to rawTo: String, subject: String, body: String, store: Store) async throws {
        let to = splitAddresses(rawTo)
        guard !to.isEmpty else { throw MailNetError.rejected("收件人地址无效") }
        guard account.smtpReady else {
            throw MailNetError.auth("账户「\(account.displayName)」还没配好 SMTP")
        }
        let client = try SMTPClient(host: account.smtpHost, port: UInt16(account.smtpPort), useTLS: account.smtpTLS == 1)
        do {
            try await client.send(user: account.smtpAccountUser, pass: account.smtpPass,
                                  fromName: account.displayName, fromAddr: account.address,
                                  to: to, subject: subject, body: body)
        } catch {
            client.close()
            throw error
        }
        // 本地留一份已发送
        let item = MailItem(accountId: account.id, subject: subject, fromName: account.displayName,
                            fromAddr: account.address, toAddrs: to.joined(separator: ", "),
                            mailDate: DateUtil.now(), body: body, folder: "已发送",
                            isRead: 1, isStarred: 0, label: "工作")
        _ = store.saveMail(item)
    }

    /// 定时队列到期发送
    @discardableResult
    static func sendOutbox(_ o: MailOutbox, store: Store) async -> Bool {
        guard let account = store.account(o.accountId) ?? store.configuredAccounts.first else {
            store.setOutboxStatus(o.id, "发送失败")
            store.addMailLog(slug: "mail-send-assist", title: "发送失败：\(String(o.subject.prefix(18)))",
                             detail: "没有可用的发信账户，请先在账户设置里填 SMTP")
            return false
        }
        do {
            try await send(account: account, to: o.toAddr, subject: o.subject, body: o.body, store: store)
            store.setOutboxStatus(o.id, "已发送")
            if o.draftId != 0, var d = store.mailDrafts.first(where: { $0.id == o.draftId }) {
                d.status = "已发送"
                store.saveMailDraft(d)
            }
            store.addMailLog(slug: "mail-send-assist", title: "已发送：\(String(o.subject.prefix(18)))",
                             detail: "\(account.displayName) → \(o.toAddr)")
            return true
        } catch {
            store.setOutboxStatus(o.id, "发送失败")
            store.addMailLog(slug: "mail-send-assist", title: "发送失败：\(String(o.subject.prefix(18)))",
                             detail: message(error))
            return false
        }
    }

    static func sendDueOutbox(store: Store) async {
        let now = DateUtil.now()
        let due = store.mailOutbox.filter { $0.status == "待发送" && !$0.sendAt.isEmpty && $0.sendAt <= now }
        for o in due { _ = await sendOutbox(o, store: store) }
    }
}
