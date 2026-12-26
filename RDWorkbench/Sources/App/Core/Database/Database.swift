// SQLite 单连接封装：整个应用只有一个 DB.shared，所有 SQL 都从这里进出。
//
// 这里只放「连接 + 执行 + 参数绑定 + meta 读写」这些底座能力：建表在 Schema.swift、
// 示例数据在 SeedData.swift、业务读写在各 Store+*.swift，改表结构时不必翻业务代码。
//
// 锁的粒度是全库串行（原因见 lock 上方注释）：系统 libsqlite3 是单连接不可并发 prepare 的编译选项，
// 定时任务 / 飞书回调 / AI 流式回调 / 主线程全在抢同一个连接，宁可排队也不要并发。
//
import Foundation
import SQLite3

// MARK: - SQLite 封装

final class DB {
    static let shared = DB()
    var handle: OpaquePointer?
    var path: String = ""
    /// 全库串行锁：定时任务 / 飞书长连接 / AI 流式回调 / 主线程都会碰同一个 sqlite 连接，
    /// 系统 libsqlite3 是「单连接不可多线程并发」的编译选项，并发 prepare 会撞坏堆内存
    /// （表现为 EXC_BAD_ACCESS in sqlite3Prepare，栈里看不出业务代码）。所有 SQL 一律排队。
    private let lock = NSRecursiveLock()

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("RDWorkbench_lw", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        // 数据目录只给当前用户（内有简历原件与密钥文件）
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
        path = base.appendingPathComponent("workbench.db").path
        if sqlite3_open(path, &handle) != SQLITE_OK {
            print("sqlite open failed")
        }
        // 外部进程（Hermes MCP / wops CLI）也会写这个库；等锁 3 秒，别让一次瞬时写锁把查询打成失败
        sqlite3_busy_timeout(handle, 3000)
        migrate()
        seed()
        // 库文件只给当前用户（内含口令派生值与加密后的凭据）
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        sealLegacySecrets()
    }

    /// 把历史上以明文存的第三方凭据原地加密（幂等：已加密的跳过，每次启动跑一遍即可）。
    /// 覆盖 repos.token/password、servers.password/private_key、mail_accounts.imap_pass/smtp_pass、
    /// meta 里的 ai_api_key / feishu_app_secret。
    private func sealLegacySecrets() {
        for r in query("SELECT id,token,password FROM repos") {
            let id = r["id"] ?? "0"
            let token = r["token"] ?? "", pass = r["password"] ?? ""
            if !token.isEmpty, !SecretVault.isSealed(token) {
                run("UPDATE repos SET token=? WHERE id=?", [SecretVault.seal(token), id])
            }
            if !pass.isEmpty, !SecretVault.isSealed(pass) {
                run("UPDATE repos SET password=? WHERE id=?", [SecretVault.seal(pass), id])
            }
        }
        for r in query("SELECT id,password,private_key FROM servers") {
            let id = r["id"] ?? "0"
            let pass = r["password"] ?? "", priKey = r["private_key"] ?? ""
            if !pass.isEmpty, !SecretVault.isSealed(pass) {
                run("UPDATE servers SET password=? WHERE id=?", [SecretVault.seal(pass), id])
            }
            if !priKey.isEmpty, !SecretVault.isSealed(priKey) {
                run("UPDATE servers SET private_key=? WHERE id=?", [SecretVault.seal(priKey), id])
            }
        }
        for r in query("SELECT id,imap_pass,smtp_pass FROM mail_accounts") {
            let id = r["id"] ?? "0"
            let imap = r["imap_pass"] ?? "", smtp = r["smtp_pass"] ?? ""
            if !imap.isEmpty, !SecretVault.isSealed(imap) {
                run("UPDATE mail_accounts SET imap_pass=? WHERE id=?", [SecretVault.seal(imap), id])
            }
            if !smtp.isEmpty, !SecretVault.isSealed(smtp) {
                run("UPDATE mail_accounts SET smtp_pass=? WHERE id=?", [SecretVault.seal(smtp), id])
            }
        }
        for key in SecretVault.metaKeys {
            if let v = query("SELECT value FROM meta WHERE key=?", [key]).first?["value"],
               !v.isEmpty, !SecretVault.isSealed(v) {
                run("INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                    [key, SecretVault.seal(v)])
            }
        }
    }

    func exec(_ sql: String) {
        lock.lock(); defer { lock.unlock() }
        sqlite3_exec(handle, sql, nil, nil, nil)
    }

    /// 重开连接。备份恢复会整体替换 db 文件，旧句柄指向的是已被删除的 inode；
    /// 不重开的话后续所有 SQL 都打在「看不见的旧库」上（读不到新数据、写入静默丢失）。
    /// 全程持锁，避免重开瞬间别的线程拿到半开的句柄。
    func reopen() {
        lock.lock(); defer { lock.unlock() }
        if let h = handle {
            if sqlite3_close(h) != SQLITE_OK {
                print("sqlite close 未成功（可能有未 finalize 的语句），继续打开新连接")
            }
        }
        handle = nil
        if sqlite3_open(path, &handle) != SQLITE_OK {
            print("sqlite reopen failed")
        }
        sqlite3_busy_timeout(handle, 3000)
    }

    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func bind(_ stmt: OpaquePointer?, _ params: [Any?]) {
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case let v as Int: sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Int64: sqlite3_bind_int64(stmt, idx, v)
            case let v as Double: sqlite3_bind_double(stmt, idx, v)
            case let v as String: sqlite3_bind_text(stmt, idx, (v as NSString).utf8String, -1, transient)
            default: sqlite3_bind_null(stmt, idx)
            }
        }
    }

    @discardableResult
    func run(_ sql: String, _ params: [Any?] = []) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        bind(stmt, params)
        sqlite3_step(stmt)
        let rows = sqlite3_changes(handle)
        let last = sqlite3_last_insert_rowid(handle)
        sqlite3_finalize(stmt)
        _ = rows
        return last
    }

    func query(_ sql: String, _ params: [Any?] = []) -> [[String: String]] {
        lock.lock(); defer { lock.unlock() }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        bind(stmt, params)
        var rows: [[String: String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let count = sqlite3_column_count(stmt)
            var row: [String: String] = [:]
            for i in 0..<count {
                let name = String(cString: sqlite3_column_name(stmt, i))
                if let cstr = sqlite3_column_text(stmt, i) {
                    row[name] = String(cString: cstr)
                } else {
                    row[name] = ""
                }
            }
            rows.append(row)
        }
        sqlite3_finalize(stmt)
        return rows
    }

    func metaGet(_ key: String) -> String? {
        let r = query("SELECT value FROM meta WHERE key=?", [key])
        guard let v = r.first?["value"] else { return nil }
        // 凭据类 meta 进出都过加密层（老明文原样返回，下次写入自动加密）
        return SecretVault.metaKeys.contains(key) ? SecretVault.open(v) : v
    }

    func metaSet(_ key: String, _ value: String) {
        let stored = SecretVault.metaKeys.contains(key) ? SecretVault.seal(value) : value
        run("INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [key, stored])
        // 设置项变更通知：在线模式下 RemoteSession 会 debounce 后增量推服务端
        NotificationCenter.default.post(name: .wbSettingChanged, object: nil, userInfo: ["key": key])
    }
}
