// 邮件模块的无 UI 自检入口：--mail-smoke、--mail-ai-smoke、--mail-mime-smoke、--mail-net-smoke、
// --mail-proto-smoke、--mail-sync-now、--mail-resync。
//
// 分层位置：App/Smoke/ 下的 extension AppState，只在 AppState.init() 收到对应参数时调用，跑完 exit。
// 维护注意：离线用例（mime / proto / mail / mail-ai）不联网，net / sync / resync 会真连服务商或写真实库；
// 输出前缀 SMOKE_MIME / SMOKE_MAIL / SMOKE_NET / SMOKE_PROTO / SYNC_NOW / RESYNC 被测试断言，收尾 cleanup 必须跑到。

import Foundation

// MARK: - 邮件模块自检（无 UI）
// --mail-mime-smoke：离线解析三封不同编码的邮件，验证主题/发件人/正文/时间
// --mail-net-smoke ：真实连服务商端口，验证 TLS 握手与协议问候（不需要授权码）

extension AppState {

    func runMailMimeSmoke() {
        // 三份样本对应三类真实踩过的坑：RFC2047 base64 中文主题、GBK 编码正文、
        // quoted-printable 软换行（= 结尾的续行），改动解析器时这几条最容易回归。
        let subjB64 = "5Li76aKY57yW56CB5rWL6K+V"
        let bodyB64 = "5pys6YKu5Lu255Sx55uR5o6n57O757uf6Ieq5Yqo5Y+R6YCB77yM6K+35Yu/55u05o6l5Zue5aSN44CC"
        let gbkB64 = "t/7O8cb3vavT2jEy1MIxyNW1vcbao6zH67ywyrHQ+LfRoaM="
        let htmlB64 = "PGh0bWw+PGJvZHk+PHA+6K6i5Y2V5pyN5YqhIFA5OSDlu7bov5/otoXov4cgODAwbXPvvIzlt7Loh6rliqjmgaLlpI3jgII8L3A+PHA+Jm5ic3A7PC9wPjwvYm9keT48L2h0bWw+"

        let sample1 = """
        From: =?UTF-8?B?6IW+6K6v5LqR5pyN5Yqh?= <noreply@tencent.com>
        To: boss@qq.com
        Subject: =?UTF-8?B?\(subjB64)?=
        Date: Wed, 28 Oct 2026 09:12:00 +0800
        MIME-Version: 1.0
        Content-Type: text/plain; charset=UTF-8
        Content-Transfer-Encoding: base64

        \(bodyB64)
        """

        let sample2 = """
        From: 监控中心 <alert@ops.local>
        To: boss@qq.com
        Subject: [ALERT] order-api latency
        Date: Wed, 28 Oct 2026 08:40:00 +0800
        MIME-Version: 1.0
        Content-Type: multipart/alternative; boundary="BOUNDARY123"

        --BOUNDARY123
        Content-Type: text/plain; charset=GBK
        Content-Transfer-Encoding: base64

        \(gbkB64)
        --BOUNDARY123
        Content-Type: text/html; charset=UTF-8
        Content-Transfer-Encoding: base64

        \(htmlB64)
        --BOUNDARY123--
        """

        let sample3 = """
        From: "云厂商市场部" <market@cloud.example>
        To: boss@qq.com
        Subject: 双 11 云产品限时 5 折
        Date: 28 Oct 2026 07:20:00 +0800
        Content-Type: text/plain; charset=UTF-8
        Content-Transfer-Encoding: quoted-printable

        全场云服务器限时 5 =E6=8A=98=EF=BC=8C=E9=80=80=E8=AE=A2=E8=AF=B7=E5=9B=9E=
        =E5=A4=8D TD=E3=80=82
        """

        var failures = 0
        func check(_ name: String, _ got: String, _ want: String) {
            let ok = got.contains(want)
            if !ok { failures += 1 }
            print("SMOKE_MIME \(ok ? "OK" : "FAIL") \(name) = \(got.replacingOccurrences(of: "\n", with: " "))")
        }

        let p1 = MailMime.parse(Data(sample1.utf8))
        check("subject1", p1.subject, "主题编码测试")
        check("from1", p1.fromName + "<" + p1.fromAddr + ">", "腾讯云服务<noreply@tencent.com>")
        check("date1", p1.date, "2026-10-28 09:12")
        check("body1", p1.body, "本邮件由监控系统自动发送")

        let p2 = MailMime.parse(Data(sample2.utf8))
        check("subject2", p2.subject, "[ALERT] order-api latency")
        check("from2", p2.fromAddr, "alert@ops.local")
        check("body2-gbk", p2.body, "服务器将于12月1日到期")

        let p3 = MailMime.parse(Data(sample3.utf8))
        check("subject3", p3.subject, "双 11 云产品限时 5 折")
        check("body3-qp", p3.body, "退订请回复 TD")

        // 日期容错 + 空正文兜底
        let p4 = MailMime.parse(Data("Subject: x\nContent-Type: text/plain\n\n".utf8))
        check("emptyBody", p4.body, "无正文")
        check("fallbackDate", p4.date.isEmpty ? "empty" : "ok", "ok")

        // IMAP FETCH 响应解码（字面量 + 结束括号）。
        // 故意把「{5} 之后的 5 个字节」拆成 feed / appendLiteral 两步喂，
        // 模拟真实网络的分片顺序——整体喂进去测不出字面量边界的问题。
        var dec = IMAPFetchDecoder()
        let rawBody = "Subject: fetch-test\r\n\r\nhello"
        _ = dec.feed("* 12 FETCH (UID 345 INTERNALDATE \"28-Oct-2026 09:12:00 +0800\" BODY[] {\(rawBody.utf8.count)}")
        dec.appendLiteral(Data(rawBody.utf8))
        _ = dec.feed(")")
        _ = dec.feed("* 13 FETCH (UID 346 INTERNALDATE \"28-Oct-2026 10:00:00 +0800\" BODY[] {5}")
        dec.appendLiteral(Data("abcde".utf8))
        _ = dec.feed(" FLAGS (\\Seen))")
        dec.flush()
        check("fetchCount", "\(dec.results.count)", "2")
        check("fetchUID", dec.results.first?.uid ?? "-", "345")
        check("fetchDate", dec.results.first?.internalDate ?? "-", "28-Oct-2026")
        check("fetchRaw", String(decoding: dec.results[0].raw, as: UTF8.self), "hello")
        check("fetchRaw2", String(decoding: dec.results.count > 1 ? dec.results[1].raw : Data(), as: UTF8.self), "abcde")

        print("SMOKE_MIME result=\(failures == 0 ? "ALL_PASS" : "FAILURES=\(failures)")")
        Foundation.exit(failures == 0 ? 0 : 1)
    }

    func runMailNetSmoke() {
        Task { @MainActor in
            let targets: [(String, UInt16, String)] = [
                ("imap.qq.com", 993, "QQ-IMAP"),
                ("imap.163.com", 993, "163-IMAP"),
                ("smtp.qq.com", 465, "QQ-SMTP"),
                ("smtp.163.com", 465, "163-SMTP")
            ]
            var ok = 0
            for (host, port, name) in targets {
                do {
                    let ch = try MailChannel(host: host, port: port, useTLS: true)
                    let t0 = Date()
                    try await ch.start()
                    let greeting = try await ch.readLine()
                    ch.close()
                    let ms = Int(Date().timeIntervalSince(t0) * 1000)
                    let good = greeting.contains("OK") || greeting.hasPrefix("220")
                    if good { ok += 1 }
                    print("SMOKE_NET \(good ? "OK" : "BAD") \(name) \(host):\(port) \(ms)ms \(String(greeting.prefix(70)))")
                } catch {
                    print("SMOKE_NET FAIL \(name) \(host):\(port) \(MailService.message(error))")
                }
            }

            // 未配置账户时的自检提示（不应崩溃、应明确告知缺什么）
            let empty = MailAccount(provider: "QQ", address: "", displayName: "空账户")
            let lines = await MailService.test(empty)
            print("SMOKE_NET emptyAccountChecks=\(lines.count) first=\(lines.first?.text ?? "-")")

            print("SMOKE_NET tls=\(ok)/\(targets.count) done")
            Foundation.exit(ok == targets.count ? 0 : 1)
        }
    }

    /// 用故意错误的授权码跑一遍协议：验证 LOGIN / AUTH LOGIN 命令拼装与错误映射（不需要真授权码）
    func runMailProtocolSmoke() {
        Task { @MainActor in
            do {
                let imap = try IMAPClient(host: "imap.qq.com", port: 993, useTLS: true)
                try await imap.connect()
                print("SMOKE_PROTO IMAP greeting=OK")
                do {
                    try await imap.login(user: "rd-smoke-test@qq.com", pass: "definitely-wrong-code")
                    print("SMOKE_PROTO IMAP = UNEXPECTED_SUCCESS（服务端竟接受了假授权码，需复查）")
                } catch {
                    print("SMOKE_PROTO IMAP authRejected = \(MailService.message(error))")
                }
                imap.close()
            } catch {
                print("SMOKE_PROTO IMAP connectFAIL \(MailService.message(error))")
            }

            do {
                SMTPClient.debug = true
                let smtp = try SMTPClient(host: "smtp.qq.com", port: 465, useTLS: true)
                do {
                    try await smtp.verifyLogin(user: "rd-smoke-test@qq.com", pass: "definitely-wrong-code")
                    print("SMOKE_PROTO SMTP = UNEXPECTED_SUCCESS")
                } catch {
                    print("SMOKE_PROTO SMTP authRejected = \(MailService.message(error))")
                }
                smtp.close()
            } catch {
                print("SMOKE_PROTO SMTP connectFAIL \(MailService.message(error))")
            }
            print("SMOKE_PROTO done")
            Foundation.exit(0)
        }
    }

    /// 用库里已配置账户跑一次真实同步（--mail-sync-now），打印新增/已读数，验证 200 条窗口与增量逻辑
    func runMailSyncNow() {
        Task { @MainActor in
            let accounts = store.configuredAccounts
            guard !accounts.isEmpty else {
                print("SYNC_NOW 没有已配置账户")
                Foundation.exit(0)
            }
            for a in accounts {
                do {
                    let n = try await MailService.sync(a, store: store)
                    let mine = store.mails.filter { $0.accountId == a.id }
                    let unread = mine.filter { $0.isRead == 0 }.count
                    let read = mine.filter { $0.isRead == 1 }.count
                    print("SYNC_NOW \(a.displayName) 新增=\(n) 该账户库内=\(mine.count) 未读=\(unread) 已读=\(read) 基准UID=\(store.account(a.id)?.lastUid ?? "-")")
                } catch {
                    print("SYNC_NOW \(a.displayName) 失败：\(MailService.message(error))")
                }
            }
            print("SYNC_NOW 全库邮件总数=\(store.mails.count)")
            Foundation.exit(0)
        }
    }

    /// 重建同步窗口（--mail-resync）：清空 UID 基准后重拉最近 200 封。
    /// 已入库的邮件不重复插入，只补齐 HTML 正文（老邮件阅读页从纯文本升级为原样渲染）。
    func runMailResync() {
        Task { @MainActor in
            let accounts = store.configuredAccounts
            guard !accounts.isEmpty else {
                print("RESYNC 没有已配置账户")
                Foundation.exit(0)
            }
            store.resetMailUidBase()
            print("RESYNC 已重置 \(accounts.count) 个账户的 UID 基准，开始重拉…")
            let r = await MailService.syncAll(store: store)
            let withHtml = store.mails.filter { !$0.htmlBody.isEmpty }.count
            print("RESYNC 账户=\(r.accounts) 新增=\(r.newMails) 全库=\(store.mails.count) 含HTML=\(withHtml)")
            if !r.errors.isEmpty { print("RESYNC 错误：\(r.errors.joined(separator: " | "))") }
            Foundation.exit(r.errors.isEmpty ? 0 : 1)
        }
    }

    /// 无 UI 自检：邮件 Agent 真实 AI 链路（导入 → 摘要 → 问答），跑完清理测试邮件。
    /// 固定两份样本是为了让输出可对比（同输入看摘要质量有没有退化）；这一步会调真实模型、消耗 token。
    func runMailAISmoke() {
        Task { @MainActor in
            let account = store.mailAccounts.first ?? MailAccount(provider: "QQ", address: "", displayName: "QQ 邮箱")
            let samples: [(String, String, String)] = [
                ("腾讯云续费确认（12 月）", "腾讯云服务 <noreply@tencent.com>",
                 "您的云服务器将于 12 月 1 日到期，请于到期前完成续费，续费金额：￥1,286.00（年付）。如需发票请在控制台提交。"),
                ("【告警】订单服务 P99 延迟超过 800ms", "监控中心 <alert@ops.local>",
                 "order-api 在 08:35-08:39 期间 P99 延迟 940ms，超过阈值 800ms，已自动恢复。影响下单接口。"),
            ]
            var ids: [Int64] = []
            for (subject, from, body) in samples {
                var m = MailItem(accountId: account.id, subject: subject, fromName: "", fromAddr: from,
                                 toAddrs: account.address, mailDate: DateUtil.now(), body: body,
                                 folder: "收件箱", isRead: 0, isStarred: 0, label: "")
                m.label = MailRules.classify(subject: m.subject, from: from, body: body)
                ids.append(store.saveMail(m))
            }
            do {
                let started = Date()
                let brief = try await MailAgentRunner.digest(store: store)
                print("SMOKE_MAIL_AI digest=\(brief.count)字 \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
                print("SMOKE_MAIL_AI digestHead=\(String(brief.prefix(120)).replacingOccurrences(of: "\n", with: " "))")

                let answer = try await MailAgentRunner.answer(question: "腾讯云续费金额是多少？什么时候到期？", store: store)
                print("SMOKE_MAIL_AI qa=\(answer.count)字")
                print("SMOKE_MAIL_AI qaHead=\(String(answer.prefix(160)).replacingOccurrences(of: "\n", with: " "))")

                let draft = try await MailAgentRunner.compose(points: "确认腾讯云年付续费，要求 12 月前开票", tone: "正式", to: "noreply@tencent.com", store: store)
                print("SMOKE_MAIL_AI compose subject=\(draft.subject) body=\(draft.body.count)字")
                print("SMOKE_MAIL_AI logs=\(store.mailLogs.count)")
                print("SMOKE_MAIL_AI done")
            } catch {
                print("SMOKE_MAIL_AI error=\(error.localizedDescription)")
            }
            for id in ids { store.deleteMail(id) }
            Foundation.exit(0)
        }
    }

    /// 无 UI 自检：邮件模块全链路（解析 → 入库 → 分类 → 统计 → 草稿 → 队列），跑完清理测试数据。
    /// 样本用「---」分隔三封，分别落在通知 / 告警 / 营销三档，用来钉住分类规则。
    func runMailSmoke() {
        let sample = """
        主题：腾讯云续费确认（12 月）
        发件人：腾讯云服务 <noreply@tencent.com>
        时间：\(DateUtil.today()) 09:12
        正文：
        您的云服务器将于 12 月 1 日到期，请于到期前完成续费，金额 ￥1,286.00。

        ---

        主题：【告警】订单服务 P99 延迟超过 800ms
        发件人：监控中心 <alert@ops.local>
        时间：\(DateUtil.today()) 08:40
        正文：
        order-api 在 08:35-08:39 P99 延迟 940ms 超过阈值，已自动恢复。

        ---

        主题：双 11 云产品限时 5 折，退订请点击
        发件人：云厂商市场部 <market@cloud.example>
        时间：\(DateUtil.today()) 07:20
        正文：
        全场云服务器限时 5 折，活动截止本周日，退订请回复 TD。
        """
        let blocks = MailImportParser.split(sample)
        print("SMOKE_MAIL blocks=\(blocks.count)")
        guard blocks.count == 3 else { print("SMOKE_MAIL 解析分块失败"); Foundation.exit(1) }

        let account = store.mailAccounts.first ?? MailAccount(provider: "QQ", address: "", displayName: "QQ 邮箱")
        print("SMOKE_MAIL accounts=\(store.mailAccounts.count)")

        var ids: [Int64] = []
        var labels: [String] = []
        for b in blocks {
            let p = MailImportParser.parse(b, fallbackAccount: account)
            var m = MailItem(accountId: account.id, subject: p.subject, fromName: p.fromName,
                             fromAddr: p.fromAddr, toAddrs: account.address, mailDate: p.mailDate,
                             body: p.body, folder: "收件箱", isRead: 0, isStarred: 0, label: "")
            m.label = MailRules.classify(subject: m.subject, from: m.fromAddr, body: m.body)
            let id = store.saveMail(m)
            ids.append(id)
            labels.append(m.label)
            print("SMOKE_MAIL parsed subject=\(p.subject) from=\(p.fromAddr) label=\(m.label) body=\(p.body.count)字")
        }

        let expected = ["通知", "告警", "营销"]
        if labels == expected {
            print("SMOKE_MAIL classify=OK \(labels.joined(separator: ","))")
        } else {
            print("SMOKE_MAIL classify=MISMATCH got=\(labels.joined(separator: ",")) want=\(expected.joined(separator: ","))")
        }

        print("SMOKE_MAIL unread=\(store.mails.filter { $0.isRead == 0 }.count) todayProcessed=\(MailStats.processedToday(store))")
        print("SMOKE_MAIL labelCounts=" + MailRules.labels.map { "\($0):\(MailStats.countByLabel(store, label: $0))" }.joined(separator: " "))

        // 草稿 + 发送队列
        let draftId = store.saveMailDraft(MailDraft(accountId: account.id, toAddr: "noreply@tencent.com",
                                                    subject: "回复：腾讯云续费确认", body: "自检草稿正文", tone: "正式", status: "待发送"))
        let sendAt = MailSendAssist.suggestSendTime()
        let outId = store.saveOutbox(MailOutbox(draftId: draftId, toAddr: "noreply@tencent.com",
                                                subject: "回复：腾讯云续费确认", body: "自检草稿正文",
                                                sendAt: sendAt, status: "待发送"))
        print("SMOKE_MAIL drafts=\(store.mailDrafts.count) outbox=\(store.mailOutbox.count) suggestAt=\(sendAt)")
        store.setOutboxStatus(outId, "已撤回")
        store.deleteMailDraft(draftId)

        // 清理
        for id in ids { store.deleteMail(id) }
        if let o = store.mailOutbox.first(where: { $0.id == outId }) {
            DB.shared.run("DELETE FROM mail_outbox WHERE id=?", [o.id])
            store.reloadMail()
        }
        print("SMOKE_MAIL cleanup mails=\(store.mails.count) drafts=\(store.mailDrafts.count)")
        print("SMOKE_MAIL done")
        Foundation.exit(0)
    }
}
