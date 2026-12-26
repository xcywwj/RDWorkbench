// Store 的邮件值守域读写：autopilot_runs / autopilot_items 两张表的存取。
//
// 这里只做表读写：分级（自动/确认）、AI 调用、执行与撤销都在 Service/Mail/MailAutopilot.swift；
// UI 只读 store.autopilotRuns / autopilotItems 并调用 MailAutopilot 的 apply/skip/undo。
// 开关 / 游标 / 每轮批量存在 meta 表（DB.metaGet），别改成 UserDefaults。
//
import Foundation

extension Store {

    // MARK: 邮件值守（v2.0 Mail Autopilot）
    //
    // 设计见 RDWorkbench/docs/邮件值守设计.md。这里只做「表读写」，不做业务判定：
    // 分级（自动/确认）、AI 调用、执行与撤销都在 MailAutopilot.swift；
    // UI 只读 store.autopilotRuns / store.autopilotItems 并调用 MailAutopilot 的 apply/skip/undo。

    func reloadAutopilot() {
        autopilotRuns = db.query("SELECT * FROM autopilot_runs ORDER BY id DESC LIMIT 30").map { r in
            AutopilotRun(id: Int64(r["id"] ?? "0") ?? 0,
                         trigger: r["trigger"] ?? "manual",
                         status: r["status"] ?? "running",
                         scanned: Int(r["scanned"] ?? "0") ?? 0,
                         applied: Int(r["applied"] ?? "0") ?? 0,
                         awaiting: Int(r["awaiting"] ?? "0") ?? 0,
                         failed: Int(r["failed"] ?? "0") ?? 0,
                         summary: r["summary"] ?? "",
                         startedAt: r["started_at"] ?? "",
                         finishedAt: r["finished_at"] ?? "")
        }
        autopilotItems = db.query("SELECT * FROM autopilot_items ORDER BY id DESC LIMIT 300").map { r in
            AutopilotItem(id: Int64(r["id"] ?? "0") ?? 0,
                          runId: Int64(r["run_id"] ?? "0") ?? 0,
                          mailId: Int64(r["mail_id"] ?? "0") ?? 0,
                          mailSubject: r["mail_subject"] ?? "",
                          mailFrom: r["mail_from"] ?? "",
                          kind: r["kind"] ?? "",
                          title: r["title"] ?? "",
                          payload: r["payload"] ?? "",
                          tier: r["tier"] ?? "confirm",
                          status: r["status"] ?? "awaiting",
                          receipt: r["receipt"] ?? "",
                          undo: r["undo"] ?? "",
                          createdAt: r["created_at"] ?? "",
                          decidedAt: r["decided_at"] ?? "")
        }
        objectWillChange.send()
    }

    /// 邮件值守总开关（默认开：装上就按 30 分钟一轮跑；可在设置页关）
    var autopilotEnabled: Bool { (db.metaGet("autopilot_enabled") ?? "1") != "0" }

    /// 开/关值守。开启时把游标锚到当前最大邮件 id：只处理「开启之后」的新邮件，不灌历史。
    func setAutopilotEnabled(_ on: Bool) {
        if on && (db.metaGet("autopilot_cursor") ?? "").isEmpty {
            let maxId = db.query("SELECT COALESCE(MAX(id),0) AS m FROM mails").first?["m"] ?? "0"
            db.metaSet("autopilot_cursor", maxId)
        }
        db.metaSet("autopilot_enabled", on ? "1" : "0")
        objectWillChange.send()
    }

    func autopilotCursor() -> Int64 { Int64(db.metaGet("autopilot_cursor") ?? "") ?? 0 }
    func setAutopilotCursor(_ mailId: Int64) {
        db.metaSet("autopilot_cursor", String(max(mailId, 0)))
    }

    /// 每轮最多处理几封（控模型成本）
    var autopilotBatch: Int {
        let v = Int(db.metaGet("autopilot_batch") ?? "") ?? 8
        return min(max(v, 1), 30)
    }

    @discardableResult
    func autopilotInsertRun(_ run: AutopilotRun) -> Int64 {
        let id = db.run("INSERT INTO autopilot_runs(trigger,status,started_at) VALUES(?,?,?)",
                        [run.trigger, "running", DateUtil.now()])
        reloadAutopilot()
        return id
    }

    func autopilotFinishRun(id: Int64, status: String, scanned: Int, applied: Int, awaiting: Int,
                            failed: Int, summary: String) {
        db.run("""
        UPDATE autopilot_runs SET status=?, scanned=?, applied=?, awaiting=?, failed=?,
            summary=?, finished_at=? WHERE id=?
        """, [status, scanned, applied, awaiting, failed, summary, DateUtil.now(), id])
        reloadAutopilot()
    }

    @discardableResult
    func autopilotInsertItem(_ item: AutopilotItem) -> Int64 {
        let id = db.run("""
        INSERT INTO autopilot_items(run_id,mail_id,mail_subject,mail_from,kind,title,payload,tier,status,receipt,undo,created_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
        """, [item.runId, item.mailId, item.mailSubject, item.mailFrom, item.kind, item.title,
              item.payload, item.tier, item.status, item.receipt, item.undo, DateUtil.now()])
        reloadAutopilot()
        return id
    }

    /// 全行更新（status / receipt / undo / decided_at 都按传入值覆盖；调用方传完整 item）
    func autopilotUpdateItem(_ item: AutopilotItem) {
        db.run("""
        UPDATE autopilot_items SET status=?, receipt=?, undo=?, decided_at=? WHERE id=?
        """, [item.status, item.receipt, item.undo, item.decidedAt, item.id])
        reloadAutopilot()
    }

    func autopilotItem(id: Int64) -> AutopilotItem? { autopilotItems.first { $0.id == id } }

    /// 待确认（设置页横幅/卡片列表用）
    var autopilotAwaitingItems: [AutopilotItem] { autopilotItems.filter { $0.isAwaiting } }

    /// 标记邮件已被值守处理（幂等：不管结论是「相关」还是「不相关」都置位，避免重复喂模型）
    func autopilotMarkMailProcessed(id: Int64, at: String) {
        db.run("UPDATE mails SET autopilot_at=? WHERE id=?", [at, id])
    }

    /// 批量版（管线收尾一次标记，减少 reload 次数）
    func autopilotMarkMailProcessed(_ mailIds: [Int64]) {
        guard !mailIds.isEmpty else { return }
        let now = DateUtil.now()
        for id in mailIds {
            db.run("UPDATE mails SET autopilot_at=? WHERE id=?", [now, id])
        }
    }
}
