import Foundation

// MARK: - 飞书端「确认卡」= 多端确认
//
// 问题：总管事的写操作（建任务/改状态/写汇报…）必须人工确认才能落库。
// 在电脑前有确认卡；但如果用户只在手机飞书上说话，动作就只能"待确认"然后丢失。
//
// 做法：飞书通道发消息时，若有写操作，就把它们做成一张卡片发到会话里，
// 每个动作两个按钮（执行 / 忽略），按钮 value 只带短 id（不塞业务参数，避免伪造）；
// 用户点按钮 → 长连接收到 type=card 的回调 → 按 id 找到待确认动作 → 执行/丢弃 → 原地更新卡片。
//
// 安全边界没变：动作依然要用户点一下才落库；卡片 value 里的 id 只在本次运行的内存队列里有效，
// 应用重启后旧卡失效（点了会提示「已过期」，不会误执行）。

/// 待确认动作（内存态）：只保留执行所需的最小信息
struct FeishuPendingAction: Identifiable {
    let id: String
    let chatId: String
    let sessionId: Int64
    let kind: String
    let args: [String: String]
    let summary: String
    var cardMessageId: String?
    /// 关联的邮件值守条目 id（>0 表示这张卡来自值守，点完要回写 autopilot_items）
    var autopilotItemId: Int64 = 0
    /// 是否已处理过（执行或忽略都算）——用于幂等，防止重复点击重复建单
    var decided = false
    var decision = ""        // "run" / "skip"
    /// 卡片是否已经真正发出去（夜间静默时先入队不推送，静默结束后补发）
    var delivered = false
    /// 是否因为夜间静默被推迟发送（只有这类条目会被 flushDeferredCards 补发）
    var deferred = false
    let createdAt: Date = Date()

    var chiefAction: ChiefAction { ChiefAction(kind: kind, args: args) }
    var isExpired: Bool { Date().timeIntervalSince(createdAt) > 24 * 3600 }
}

extension FeishuService {

    // MARK: 入队

    /// 把本轮待确认动作登记进内存队列，返回会出现在卡片上的条目
    /// - autopilotItemId：邮件值守条目 id（点完回写 autopilot_items），普通对话传 0
    func enqueueConfirm(actions: [ChiefAction], chatId: String, sessionId: Int64,
                        autopilotItemId: Int64 = 0) -> [FeishuPendingAction] {
        // 顺手清掉 24 小时前的僵尸条目，避免队列无限涨
        pendingActions = pendingActions.filter { !$0.value.isExpired }
        var out: [FeishuPendingAction] = []
        for a in actions {
            let id = String(UUID().uuidString.prefix(8)).lowercased()
            var p = FeishuPendingAction(id: id, chatId: chatId, sessionId: sessionId,
                                        kind: a.kind, args: a.args, summary: a.summary)
            p.autopilotItemId = autopilotItemId
            pendingActions[id] = p
            out.append(p)
        }
        return out
    }

    // MARK: 卡片

    /// 生成确认卡 JSON（纯函数，便于单测/自检）
    /// 用飞书消息卡片 v1 结构（config/header/elements），按钮回调经长连接以 type=card 送达。
    nonisolated static func confirmCardJSON(_ pending: [FeishuPendingAction], headline: String) -> [String: Any] {
        var elements: [[String: Any]] = [
            ["tag": "div", "text": ["tag": "lark_md", "content": headline]],
            ["tag": "hr"],
        ]
        for p in pending {
            elements.append(["tag": "div",
                             "text": ["tag": "lark_md", "content": "**\(p.summary)**"]])
            elements.append([
                "tag": "action",
                "actions": [
                    ["tag": "button",
                     "text": ["tag": "plain_text", "content": "执行"],
                     "type": "primary",
                     "value": ["act": "run", "pid": p.id]],
                    ["tag": "button",
                     "text": ["tag": "plain_text", "content": "忽略"],
                     "type": "default",
                     "value": ["act": "skip", "pid": p.id]],
                ],
            ])
        }
        elements.append(["tag": "note",
                         "elements": [["tag": "plain_text",
                                       "content": "执行才会写入工作台；忽略则什么都不改。卡片 24 小时内有效。"]]])
        return [
            "config": ["wide_screen_mode": true],
            "header": ["title": ["tag": "plain_text", "content": "待确认 · \(pending.count) 项"]],
            "elements": elements,
        ]
    }

    /// 发送确认卡。返回 nil = 成功；否则为错误描述（调用方退回文字提示）
    @discardableResult
    func sendConfirmCard(_ pending: [FeishuPendingAction], chatId: String,
                         replyTo: String?, threaded: Bool,
                         headline: String = "总管事想动这些数据，确认一下：") async -> String? {
        guard !pending.isEmpty else { return "没有待确认动作" }
        let card = Self.confirmCardJSON(pending, headline: headline)
        guard let content = (try? JSONSerialization.data(withJSONObject: card))
                .flatMap({ String(data: $0, encoding: .utf8) }) else {
            return "确认卡 JSON 序列化失败"
        }
        do {
            var obj: [String: Any]
            if let replyTo, threaded {
                obj = try await imAPI("/messages/\(replyTo)/reply",
                                      body: ["msg_type": "interactive", "content": content])
            } else {
                obj = try await imAPI("/messages?receive_id_type=chat_id",
                                      body: ["receive_id": chatId, "msg_type": "interactive", "content": content])
            }
            // 记下卡片消息 id：执行后原地更新，让卡片变成结果态（按钮消失）
            let mid = (obj["data"] as? [String: Any])?["message_id"] as? String ?? ""
            for p in pending {
                if var cur = pendingActions[p.id] {
                    cur.cardMessageId = mid
                    cur.delivered = true
                    cur.deferred = false
                    pendingActions[p.id] = cur
                }
            }
            Self.log("confirm card sent chat=\(chatId) items=\(pending.count) mid=\(mid)")
            return nil
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Self.log("confirm card failed chat=\(chatId) err=\(msg)")
            return msg
        }
    }

    /// 执行后用结果覆盖原卡片（去掉按钮，避免重复点击）
    func updateConfirmCard(messageId: String, receipt: String) async {
        let card: [String: Any] = [
            "config": ["wide_screen_mode": true],
            "elements": [["tag": "markdown", "content": receipt]],
        ]
        guard let content = (try? JSONSerialization.data(withJSONObject: card))
                .flatMap({ String(data: $0, encoding: .utf8) }) else { return }
        do {
            _ = try await imAPI("/messages/\(messageId)", body: ["content": content], method: "PATCH")
        } catch {
            Self.log("confirm card update failed mid=\(messageId) err=\(error.localizedDescription)")
        }
    }

    // MARK: 回调

    /// 从卡片回调 payload 里取 (动作, 待确认 id, 卡片消息 id)。兼容两种回调结构：
    ///   新版（卡片 2.0 / 长连接）：{"header":{"event_type":"card.action.trigger"},"event":{"action":{"value":{...}},"context":{"open_message_id":...}}}
    ///   旧版：{"action":{"value":{...}},"open_message_id":...}
    nonisolated static func parseCardAction(_ payload: Data) -> (act: String, pid: String, messageId: String)? {
        guard let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        var action = obj["action"] as? [String: Any]
        var messageId = (obj["open_message_id"] as? String) ?? ""
        if let event = obj["event"] as? [String: Any] {
            if action == nil { action = event["action"] as? [String: Any] }
            if messageId.isEmpty {
                messageId = ((event["context"] as? [String: Any])?["open_message_id"] as? String) ?? ""
            }
        }
        // 兼容 value 是 JSON 字符串的版本
        if let raw = action?["value"] as? String,
           let data = raw.data(using: .utf8),
           let inner = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            action = ["value": inner]
        }
        guard let value = action?["value"] as? [String: Any] else { return nil }
        let act = (value["act"] as? String) ?? ""
        let pid = (value["pid"] as? String) ?? ""
        guard !pid.isEmpty else { return nil }
        return (act, pid, messageId)
    }

    /// 处理卡片按钮点击（长连接 type=card → 这里）
    func handleConfirmCard(_ payload: Data) async {
        guard let (act, pid, messageId) = Self.parseCardAction(payload) else {
            Self.log("confirm callback 解析失败 payload=\(String(data: payload.prefix(200), encoding: .utf8) ?? "")")
            return
        }
        // 过期/未知：把那张卡片改成「已过期」，不联网查会话、不误执行
        guard pendingActions[pid] != nil else {
            Self.log("confirm callback 未知/过期 pid=\(pid)")
            if !messageId.isEmpty {
                await updateConfirmCard(messageId: messageId, receipt: "⚠️ 这条确认已过期（工作台重启或已处理），请重新发起。")
            }
            return
        }
        let receipt = await decidePending(id: pid, run: act == "run")
        Self.log("confirm callback pid=\(pid) act=\(act) receipt=\(receipt.prefix(60))")

        guard let p = pendingActions[pid] else { return }
        let mid = p.cardMessageId ?? messageId
        if !mid.isEmpty {
            await updateConfirmCard(messageId: mid, receipt: receipt)
        }
        if p.sessionId > 0, let store = storeRef {
            store.appendChat(session: p.sessionId, role: "assistant", text: receipt)
        }
    }

    /// 真正执行/丢弃一个待确认动作，返回给用户看的回执（幂等：重复点击不重复执行）
    ///
    /// 邮件值守（v2.0）的条目额外挂 `autopilotItemId`：DB 是唯一事实来源，
    /// 点完要把 autopilot_items 的状态回写（否则设置页会一直显示「待确认」）。
    func decidePending(id: String, run: Bool) async -> String {
        guard var p = pendingActions[id] else { return "⚠️ 这条确认已过期，请重新发起。" }
        if p.decided {
            return p.decision == "run" ? "✅ 这条已经执行过了：\(p.summary)" : "⏭ 这条已经忽略过了：\(p.summary)"
        }
        guard !p.isExpired else { return "⚠️ 这条确认已超过 24 小时，请重新发起。" }

        // 值守条目：先看 DB 里是否已被「设置页/上一张卡」处理过，避免重复落库
        var linked: AutopilotItem?
        if p.autopilotItemId > 0, let store = storeRef {
            linked = store.autopilotItem(id: p.autopilotItemId)
            if let it = linked, it.status != "awaiting" {
                p.decided = true; p.decision = run ? "run" : "skip"
                pendingActions[id] = p
                return "⏭ 这条已经处理过了：\(it.title)（\(it.statusName)）"
            }
        }

        if !run {
            p.decided = true; p.decision = "skip"
            pendingActions[id] = p
            // 值守条目统一走 MailAutopilot.skip：它负责改状态、写回执、刷新列表（幂等）
            if let it = linked, let store = storeRef {
                return MailAutopilot.skip(itemId: it.id, store: store)
            }
            return "⏭ 已忽略：\(p.summary)"
        }
        guard let store = storeRef else { return "⚠️ 工作台还没就绪，稍后再点一次。" }
        // 值守条目统一走 MailAutopilot.apply（与设置页 / 首页确认卡同一入口）：
        // 以前这里直接调 ChiefExecutor 再手写状态，把「❓ 需要澄清」误记成 failed，
        // 用户再也没法重试；apply 里对 ❓ 会保持 awaiting。
        if let it = linked {
            let r = MailAutopilot.apply(itemId: it.id, store: store)
            if !r.hasPrefix("❓") && !r.hasPrefix("❌") {
                p.decided = true; p.decision = "run"
                pendingActions[id] = p
            }
            return r
        }
        let r = await ChiefExecutor.performAsync(p.chiefAction, store: store)
        p.decided = true; p.decision = "run"
        pendingActions[id] = p
        if r.hasPrefix("❓") { return "❓ 未执行：\(r)" }
        if r.hasPrefix("❌") { return "⚠️ \(p.summary) 失败：\(r)" }
        return "✅ 已执行：\(p.summary)" + (r.isEmpty ? "" : "（\(r)）")
    }

    // MARK: - 邮件值守（v2.0）：把待确认项做成一张飞书确认卡
    //
    // 与对话确认卡共用同一套 pending 队列 / 按钮协议 / 执行器，区别只有两点：
    //   1. 卡片标题与摘要带「值守」语境（哪封邮件、要动什么）
    //   2. 每条挂 autopilotItemId，点完回写 autopilot_items，设置页状态跟着变
    // 只推 confirm 档（自动档已经在管线里落库了，不该再出现在确认卡上）。

    /// 返回 nil = 已推送成功；非 nil = 失败原因（调用方降级为系统通知，条目仍留在设置页可手点）
    func pushAutopilotItems(_ items: [AutopilotItem]) async -> String? {
        let targets = items.filter { $0.tier == "confirm" && $0.isAwaiting && AutopilotPolicy.isSupported($0.kind) }
        guard !targets.isEmpty else { return nil }
        guard let chatId = Self.firstMappedChatId() else {
            return "还没有飞书会话映射（先在飞书里给机器人发一句话）"
        }
        var pend: [FeishuPendingAction] = []
        for it in targets {
            let pid = String(UUID().uuidString.prefix(8)).lowercased()
            var p = FeishuPendingAction(id: pid, chatId: chatId, sessionId: 0,
                                        kind: it.kind, args: Self.cardArgs(for: it),
                                        summary: "《\(String(it.mailSubject.prefix(24)))》→ \(it.kindName)：\(it.title)")
            p.autopilotItemId = it.id
            pendingActions[pid] = p
            pend.append(p)
        }
        // 夜间静默：只入队不推送，静默结束后由 flushDeferredCards() 补发
        if QuietHours.current() {
            for p in pend { pendingActions[p.id]?.deferred = true }
            Self.log("autopilot card deferred (quiet \(QuietHours.windowText)) items=\(pend.count)")
            return nil
        }
        let err = await sendConfirmCard(pend, chatId: chatId, replyTo: nil, threaded: false,
                                        headline: "邮件值守 · \(pend.count) 件事等你确认")
        if err == nil { Self.log("autopilot card sent chat=\(chatId) items=\(pend.count)") }
        return err
    }

    /// 夜间静默结束后的补发：把静默期间攒下的确认卡按会话合并成一张发出去。
    /// 只补 deferred 且未送达的条目；用户对话里的卡（回复中带按钮）是用户主动触发，不进这里。
    /// 由 AppState 的 15 秒定时器调用，内部 120 秒节流。
    func flushDeferredCards() {
        guard !QuietHours.current() else { return }
        guard Date().timeIntervalSince(lastDeferredFlush) > 120 else { return }
        let deferred = pendingActions.values.filter {
            $0.deferred && !$0.delivered && !$0.decided && !$0.isExpired
        }
        guard !deferred.isEmpty else { return }
        lastDeferredFlush = Date()
        let groups = Dictionary(grouping: deferred, by: { $0.chatId })
        for (chatId, items) in groups {
            let sorted = items.sorted { $0.createdAt < $1.createdAt }
            Task { @MainActor in
                let err = await self.sendConfirmCard(sorted, chatId: chatId, replyTo: nil, threaded: false,
                                                     headline: "夜间值守 · \(sorted.count) 件事等你确认")
                Self.log("deferred card flush chat=\(chatId) items=\(sorted.count) err=\(err ?? "ok")")
            }
        }
    }

    /// 值守条目的参数 → 确认卡回调参数：执行器认的字段名与模型给的不完全一致。
    /// 目前只有 set_task_status：AutopilotPolicy 规定用 task（任务标题），
    /// 而 ChiefExecutor.setTaskStatus 认的是 title / taskId —— 不映射会出现「点了执行却说没找到任务」。
    nonisolated static func cardArgs(for item: AutopilotItem) -> [String: String] {
        var args = item.args
        if item.kind == "set_task_status", args["title"] == nil, args["taskId"] == nil {
            let key = (args["task"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { args["title"] = key }
        }
        return args
    }

    // MARK: - 无 UI 自检：--feishu-confirm-smoke
    //
    // 验证「入队 → 卡片结构 → 回调解析 → 执行/忽略 → 幂等 → 清理」整条链路。
    // 不联网（不发卡片、不更新卡片），只跑协议与执行器；会真的建一条测试任务再删掉。
    func confirmSmoke(store: Store) async -> Bool {
        var ok = true
        // 自检模式跳过了自动连接，storeRef 还没被赋值；执行器要靠它读写 Store
        storeRef = store
        func check(_ cond: Bool, _ label: String) {
            print("FEISHU_CONFIRM \(cond ? "OK  " : "FAIL") \(label)")
            if !cond { ok = false }
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let runTitle = "飞书确认自检-执行-\(stamp)"
        let skipTitle = "飞书确认自检-忽略-\(stamp)"

        // 1) 入队 + 卡片结构
        let runAction = ChiefAction(kind: "create_task", args: ["title": runTitle])
        let queued = enqueueConfirm(actions: [runAction], chatId: "oc_smoke", sessionId: 0)
        check(queued.count == 1, "入队 count=\(queued.count)")
        let card = Self.confirmCardJSON(queued, headline: "自检")
        let json = (try? JSONSerialization.data(withJSONObject: card))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(json.contains("执行") && json.contains("忽略") && json.contains(queued[0].id),
              "卡片含执行/忽略按钮且带 pid")

        // 2) 回调解析（新版结构）
        let payload: [String: Any] = [
            "schema": "2.0",
            "header": ["event_type": "card.action.trigger"],
            // 不带 context.open_message_id：自检不应该产生任何网络请求（更新卡片要用真实 message_id）
            "event": ["action": ["tag": "button", "value": ["act": "run", "pid": queued[0].id]]],
        ]
        let data = try? JSONSerialization.data(withJSONObject: payload)
        let parsed = data.flatMap { Self.parseCardAction($0) }
        check(parsed?.act == "run" && parsed?.pid == queued[0].id,
              "解析回调 act=\(parsed?.act ?? "-") pid=\(parsed?.pid ?? "-")")

        // 3) 点「执行」→ 真的落库
        if let data { await handleConfirmCard(data) }
        store.reload()
        let created = DB.shared.query("SELECT id FROM tasks WHERE title=?", [runTitle]).count
        check(created == 1, "点执行后任务落库 count=\(created)")

        // 4) 重复点击：不重复执行
        if let data { await handleConfirmCard(data) }
        store.reload()
        let again = DB.shared.query("SELECT id FROM tasks WHERE title=?", [runTitle]).count
        check(again == 1, "重复点击不重复建单 count=\(again)")

        // 5) 点「忽略」→ 不落库
        let skipAction = ChiefAction(kind: "create_task", args: ["title": skipTitle])
        let sq = enqueueConfirm(actions: [skipAction], chatId: "oc_smoke", sessionId: 0)
        let skipPayload: [String: Any] = [
            "schema": "2.0",
            "header": ["event_type": "card.action.trigger"],
            "event": ["action": ["tag": "button", "value": ["act": "skip", "pid": sq[0].id]]],
        ]
        if let d2 = try? JSONSerialization.data(withJSONObject: skipPayload) { await handleConfirmCard(d2) }
        let skipped = DB.shared.query("SELECT id FROM tasks WHERE title=?", [skipTitle]).count
        check(skipped == 0, "点忽略后未落库 count=\(skipped)")

        // 6) 走真实的「事件分派」路径：type=event + event_type=card.action.trigger
        //    （线上 bug：回调其实到了，但 handleEvent 没有这个分支，被 default 静默丢掉）
        let routeTitle = "飞书确认自检-分派-\(stamp)"
        let rq = enqueueConfirm(actions: [ChiefAction(kind: "create_task", args: ["title": routeTitle])],
                                chatId: "oc_smoke", sessionId: 0)
        let routeEvent: [String: Any] = [
            "schema": "2.0",
            "header": ["event_type": "card.action.trigger", "event_id": "evt_smoke"],
            "event": ["operator": ["open_id": "ou_smoke"],
                      "action": ["tag": "button", "value": ["act": "run", "pid": rq[0].id]],
                      "context": ["open_message_id": "", "open_chat_id": "oc_smoke"]],
        ]
        if let d3 = try? JSONSerialization.data(withJSONObject: routeEvent) {
            handleEvent(d3)                       // 异步派发
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        store.reload()
        let routed = DB.shared.query("SELECT id FROM tasks WHERE title=?", [routeTitle]).count
        check(routed == 1, "经 handleEvent 分派（card.action.trigger）也能执行 count=\(routed)")

        // 7) 旧版回调结构也要能解析
        let legacy: [String: Any] = ["action": ["value": ["act": "run", "pid": "abcd1234"]],
                                     "open_message_id": "om_x"]
        let legacyParsed = (try? JSONSerialization.data(withJSONObject: legacy))
            .flatMap { Self.parseCardAction($0) }
        check(legacyParsed?.act == "run" && legacyParsed?.pid == "abcd1234", "兼容旧版回调结构")

        // 8) 未知/过期 pid 不执行
        check(pendingActions["deadbeef"] == nil, "未知 pid 不在队列")

        // 清理测试数据
        DB.shared.run("DELETE FROM tasks WHERE title IN (?,?,?)", [runTitle, skipTitle, routeTitle])
        store.reload()
        pendingActions.removeAll()
        print("FEISHU_CONFIRM done ok=\(ok)")
        return ok
    }
}

// MARK: - 真人验收：从「正在运行的应用」发一张真的确认卡
//
// 用法：先退出旧实例，再用 `--feishu-confirm-live` 启动应用（不要退出），
// 应用会把卡片发到最近一次与机器人对话的飞书会话；用户在飞书点「执行/忽略」，
// 长连接收到回调 → 落库/忽略 → 卡片原地变成结果态。
// 注意：待确认动作在内存里，应用重启后旧卡失效（会显示已过期）。

extension FeishuService {
    /// 最近一次飞书会话的 chat_id（meta feishu_chat_map 的 key）
    nonisolated static func firstMappedChatId() -> String? {
        guard let raw = DB.shared.metaGet("feishu_chat_map"),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              !obj.isEmpty else { return nil }
        // 取「映射到的会话最后活跃时间」最新的那个。
        // 原实现按 chat_id 字典序取最大，和活跃程度无关——多会话时晨报/确认卡会推到错的会话里。
        // 会话已被删（映射还在）时 updated_at 为空，排最后；同一时间用会话 id 兜底。
        var bestChat: String?
        var bestKey = ""
        for (chatId, value) in obj {
            let sid = Int64((value as? NSNumber)?.int64Value ?? 0)
            let updated = sid != 0
                ? (DB.shared.query("SELECT updated_at FROM chat_sessions WHERE id=?", [sid]).first?["updated_at"] ?? "")
                : ""
            let key = "\(updated)|\(String(format: "%012lld", sid))"
            if bestChat == nil || key > bestKey {
                bestChat = chatId
                bestKey = key
            }
        }
        return bestChat
    }

    @discardableResult
    func sendLiveConfirmCard(store: Store) async -> Bool {
        storeRef = store
        let c = Self.loadConfig()
        guard c.enabled, !c.appId.isEmpty, !c.appSecret.isEmpty else {
            print("FEISHU_CONFIRM_LIVE FAIL 飞书未启用或未配置凭证")
            return false
        }
        guard let chatId = Self.firstMappedChatId() else {
            print("FEISHU_CONFIRM_LIVE FAIL 还没有飞书会话映射（先在飞书里给机器人发一句话）")
            return false
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let title = "飞书确认卡实测-\(stamp)"
        let action = ChiefAction(kind: "create_task", args: ["title": title])
        let q = enqueueConfirm(actions: [action], chatId: chatId, sessionId: 0)
        let err = await sendConfirmCard(q, chatId: chatId, replyTo: nil, threaded: false)
        if let err {
            print("FEISHU_CONFIRM_LIVE FAIL \(err)")
            return false
        }
        print("FEISHU_CONFIRM_LIVE sent chat=\(chatId) pid=\(q[0].id) title=\(title)")
        return true
    }
}
