// Store 的本地执行审计日志读写（终端 / Python / 文件 / 网页每次执行都留痕）。
//
// 为什么放 Data 层：执行逻辑在 Service/Ops/LocalExec，落库统一走 Store，
// 设置页只读 `store.localExecLogs`，不直接 SQL。
// 只保留最近 100 条：审计目的是「最近它干了什么」，不是长期归档；清空入口在设置页。
//
import Foundation

extension Store {

    func reloadLocalExecLogs() {
        localExecLogs = db.query("SELECT * FROM local_exec_log ORDER BY id DESC LIMIT 100").map { r in
            LocalExecLog(id: Int64(r["id"] ?? "0") ?? 0,
                         kind: r["kind"] ?? "",
                         target: r["target"] ?? "",
                         ok: Int(r["ok"] ?? "0") ?? 0,
                         exitCode: Int(r["exit_code"] ?? "0") ?? 0,
                         duration: Double(r["duration"] ?? "0") ?? 0,
                         outputPreview: r["output_preview"] ?? "",
                         source: r["source"] ?? "",
                         createdAt: r["created_at"] ?? "")
        }
    }

    /// 记一条执行审计；target/预览会截断，避免日志被一条长命令撑爆
    func addLocalExecLog(kind: String, target: String, result: LocalExecResult, source: String) {
        let preview = result.error.isEmpty ? result.output : result.error
        db.run("""
            INSERT INTO local_exec_log(kind,target,ok,exit_code,duration,output_preview,source,created_at)
            VALUES(?,?,?,?,?,?,?,?)
            """, [kind,
                  String(target.prefix(300)),
                  result.ok ? 1 : 0,
                  Int(result.exitCode),
                  result.duration,
                  String(preview.prefix(400)),
                  source,
                  DateUtil.now()])
        reloadLocalExecLogs()
    }

    func clearLocalExecLogs() {
        db.run("DELETE FROM local_exec_log")
        reloadLocalExecLogs()
    }
}
