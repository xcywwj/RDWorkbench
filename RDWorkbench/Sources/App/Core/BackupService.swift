import Foundation
import AppKit
import SQLite3

// MARK: - 备份与恢复
//
// 把整站数据打包成一个 zip，用于换机迁移 / 手工备份。备份包含：
//   data/workbench.db   —— SQLite 主库：业务数据、AI 配置、解锁口令派生值、
//                          定时任务、总管事会话与运行记录（都在库里的表）
//   resumes/            —— 简历原件（candidate_files.rel_path 指向的文件）
//   workspace/          —— 总管事工作区 ~/.rdworkbench_lw（SOUL/USER/MEMORY + skills/*.md）
//   manifest.json       —— 格式版本 + 条数统计，导入时校验
//
// 不在备份里：钥匙串里的东西（本应用没有：口令派生值也在库里）、Git 仓库本体（那是远端）。
// 解锁密码随库迁移；换机后如果不想保留，可在设置里改掉。

enum BackupService {
    static let formatVersion = 1

    // MARK: 条数统计（导出凭据 / 导入预览共用）

    struct Counts {
        var projects = 0, tasks = 0, members = 0, reports = 0
        var meetings = 0, events = 0, talks = 0, candidates = 0
        var repos = 0, servers = 0, skills = 0, mails = 0
        var chatMessages = 0, resumeFiles = 0, workspaceFiles = 0

        /// 「备份里有什么」的明细清单
        var manifest: [(String, String)] {
            [
                ("项目 / 任务 / 成员", "\(projects) / \(tasks) / \(members)"),
                ("汇报 / 会议 / 日程 / 谈话", "\(reports) / \(meetings) / \(events) / \(talks)"),
                ("简历与原件", "\(candidates) 份 / \(resumeFiles) 个附件"),
                ("邮件", "\(mails) 封"),
                ("Git 仓库 / 服务器", "\(repos) 个 / \(servers) 台"),
                ("技能 / 会话消息", "\(skills) 个 / \(chatMessages) 条"),
                ("总管事工作区文件", "\(workspaceFiles) 个"),
                ("AI 配置与解锁口令", "随数据库一起迁移"),
            ]
        }

        static func count(_ sql: String) -> Int {
            let r = DB.shared.query("SELECT COUNT(*) AS c FROM \(sql)")
            return Int(r.first?["c"] ?? "0") ?? 0
        }

        static func current(store: Store) -> Counts {
            var c = Counts()
            c.projects = store.projects.count
            c.tasks = store.tasks.count
            c.members = store.members.count
            c.reports = store.reports.count
            c.meetings = store.meetings.count
            c.events = store.events.count
            c.talks = store.talks.count
            c.candidates = store.candidates.count
            c.repos = store.repos.count
            c.servers = store.servers.count
            c.skills = store.stewardSkills.count
            c.mails = count("mails")
            c.chatMessages = count("steward_chat")
            c.resumeFiles = count("candidate_files")
            c.workspaceFiles = workspaceFileCount()
            return c
        }
    }

    // MARK: 路径

    static var appSupportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("RDWorkbench_lw", isDirectory: true)
    }
    static var dbURL: URL { appSupportDir.appendingPathComponent("workbench.db") }
    static var resumesDir: URL { appSupportDir.appendingPathComponent("resumes", isDirectory: true) }
    static var workspaceDir: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".rdworkbench_lw", isDirectory: true) }

    static func workspaceFileCount() -> Int {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: workspaceDir, includingPropertiesForKeys: nil) else { return 0 }
        var n = 0
        for case _ as URL in en { n += 1 }
        return n
    }

    // MARK: 导出

    /// 打包到 dest（.zip），返回统计。失败抛错，staging 目录自动清理。
    @discardableResult
    static func export(to dest: URL, store: Store) throws -> Counts {
        let fm = FileManager.default
        let counts = Counts.current(store: store)

        let staging = fm.temporaryDirectory.appendingPathComponent("wb-backup-\(Int(Date().timeIntervalSince1970))")
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        // 1) 主库：拷前做一次 checkpoint，确保 -wal（若有）并入主文件
        DB.shared.exec("PRAGMA wal_checkpoint(TRUNCATE)")
        try fm.copyItem(at: dbURL, to: staging.appendingPathComponent("workbench.db"))
        // 保险：journal / wal 文件若存在也一并带上
        for suffix in ["-wal", "-shm", "-journal"] {
            let p = URL(fileURLWithPath: dbURL.path + suffix)
            if fm.fileExists(atPath: p.path) {
                try? fm.copyItem(at: p, to: staging.appendingPathComponent("workbench.db" + suffix))
            }
        }

        // 2) 简历原件
        if fm.fileExists(atPath: resumesDir.path) {
            try fm.createDirectory(at: staging.appendingPathComponent("resumes"), withIntermediateDirectories: true)
            for f in (try? fm.contentsOfDirectory(at: resumesDir, includingPropertiesForKeys: nil)) ?? [] {
                try? fm.copyItem(at: f, to: staging.appendingPathComponent("resumes/\(f.lastPathComponent)"))
            }
        }

        // 3) 总管事工作区
        if fm.fileExists(atPath: workspaceDir.path) {
            try fm.createDirectory(at: staging.appendingPathComponent("workspace"), withIntermediateDirectories: true)
            for f in (try? fm.contentsOfDirectory(at: workspaceDir, includingPropertiesForKeys: nil)) ?? [] {
                try? fm.copyItem(at: f, to: staging.appendingPathComponent("workspace/\(f.lastPathComponent)"))
            }
        }

        // 4) manifest
        let manifest: [String: Any] = [
            "app": "RDWorkbench",
            "format": formatVersion,
            "createdAt": DateUtil.now(),
            "counts": [
                "projects": counts.projects, "tasks": counts.tasks, "members": counts.members,
                "reports": counts.reports, "meetings": counts.meetings, "events": counts.events,
                "talks": counts.talks, "candidates": counts.candidates, "repos": counts.repos,
                "servers": counts.servers, "skills": counts.skills, "mails": counts.mails,
                "chatMessages": counts.chatMessages, "resumeFiles": counts.resumeFiles,
                "workspaceFiles": counts.workspaceFiles,
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: staging.appendingPathComponent("manifest.json"))

        // 5) 压缩（备份包含全部业务数据，权限收紧到仅当前用户）
        try zipDir(staging, to: dest)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
        return counts
    }

    // MARK: 导入

    enum ImportError: LocalizedError {
        case badZip, badManifest, missingDB, badDBFile

        var errorDescription: String? {
            switch self {
            case .badZip: return "备份包无法解压，文件可能已损坏"
            case .badManifest: return "不是本应用的备份包（缺少 manifest.json）"
            case .missingDB: return "备份包里没有数据库文件，内容不完整"
            case .badDBFile: return "备份包里的数据库文件无法识别"
            }
        }
    }

    /// 解包 + 校验，返回包内统计供确认弹窗展示；解包目录由调用方持有或自动清理
    static func inspect(_ zipURL: URL, outDir: URL) throws -> Counts {
        let fm = FileManager.default
        try? fm.removeItem(at: outDir)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        try unzip(zipURL, to: outDir)

        guard fm.fileExists(atPath: outDir.appendingPathComponent("manifest.json").path) else {
            throw ImportError.badManifest
        }
        let dbFile = outDir.appendingPathComponent("workbench.db")
        guard fm.fileExists(atPath: dbFile.path) else { throw ImportError.missingDB }
        // 数据库文件头校验
        if let head = try? FileHandle(forReadingFrom: dbFile).readData(ofLength: 16),
           let s = String(data: head, encoding: .ascii), !s.hasPrefix("SQLite format 3") {
            throw ImportError.badDBFile
        }

        var c = Counts()
        if let data = try? Data(contentsOf: outDir.appendingPathComponent("manifest.json")),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let cs = obj["counts"] as? [String: Any] {
            c.projects = cs["projects"] as? Int ?? 0
            c.tasks = cs["tasks"] as? Int ?? 0
            c.members = cs["members"] as? Int ?? 0
            c.reports = cs["reports"] as? Int ?? 0
            c.meetings = cs["meetings"] as? Int ?? 0
            c.events = cs["events"] as? Int ?? 0
            c.talks = cs["talks"] as? Int ?? 0
            c.candidates = cs["candidates"] as? Int ?? 0
            c.repos = cs["repos"] as? Int ?? 0
            c.servers = cs["servers"] as? Int ?? 0
            c.skills = cs["skills"] as? Int ?? 0
            c.mails = cs["mails"] as? Int ?? 0
            c.chatMessages = cs["chatMessages"] as? Int ?? 0
            c.resumeFiles = cs["resumeFiles"] as? Int ?? 0
            c.workspaceFiles = cs["workspaceFiles"] as? Int ?? 0
        }
        return c
    }

    /// 真正落盘：先把当前数据整体留一份回滚备份，再替换。
    /// 完成后需要重启应用（调用方负责提示并退出）。
    static func restore(from outDir: URL) throws {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)

        // 1) 回滚备份：当前 db + 简历 + 工作区
        let rollback = appSupportDir.appendingPathComponent("rollback-\(stamp)", isDirectory: true)
        try? fm.createDirectory(at: rollback, withIntermediateDirectories: true)
        if fm.fileExists(atPath: dbURL.path) { try? fm.copyItem(at: dbURL, to: rollback.appendingPathComponent("workbench.db")) }
        if fm.fileExists(atPath: resumesDir.path) { try? fm.copyItem(at: resumesDir, to: rollback.appendingPathComponent("resumes")) }
        if fm.fileExists(atPath: workspaceDir.path) { try? fm.copyItem(at: workspaceDir, to: rollback.appendingPathComponent("rdworkbench")) }

        // 2) 关库、换库
        //    先拷到同目录临时文件，确认新库能拷出来再动旧库——避免「旧库已删、新库拷贝失败」两头空。
        let incoming = appSupportDir.appendingPathComponent("workbench.db.restoring")
        try? fm.removeItem(at: incoming)
        try fm.copyItem(at: outDir.appendingPathComponent("workbench.db"), to: incoming)

        if let h = DB.shared.handle { sqlite3_close(h) }
        DB.shared.handle = nil
        // 必须有重开：换库后旧句柄指向的是已删除的 inode，不重开的话后续读写全打在「看不见的旧库」上。
        // 成功和失败路径都要重开，所以放在 defer 里。
        defer { DB.shared.reopen() }
        try? fm.removeItem(at: dbURL)
        try fm.moveItem(at: incoming, to: dbURL)
        for suffix in ["-wal", "-shm", "-journal"] {
            try? fm.removeItem(at: URL(fileURLWithPath: dbURL.path + suffix))
            let packed = outDir.appendingPathComponent("workbench.db" + suffix)
            if fm.fileExists(atPath: packed.path) {
                try? fm.copyItem(at: packed, to: URL(fileURLWithPath: dbURL.path + suffix))
            }
        }

        // 3) 简历原件整体替换
        if fm.fileExists(atPath: outDir.appendingPathComponent("resumes").path) {
            try? fm.removeItem(at: resumesDir)
            try fm.copyItem(at: outDir.appendingPathComponent("resumes"), to: resumesDir)
        }

        // 4) 工作区整体替换（SOUL/USER/MEMORY + skills）
        let wsSrc = outDir.appendingPathComponent("workspace")
        if fm.fileExists(atPath: wsSrc.path) {
            try? fm.removeItem(at: workspaceDir)
            try fm.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
            for f in (try? fm.contentsOfDirectory(at: wsSrc, includingPropertiesForKeys: nil)) ?? [] {
                try? fm.copyItem(at: f, to: workspaceDir.appendingPathComponent(f.lastPathComponent))
            }
        }
    }

    /// 回滚备份目录列表（给 UI 提示用，最多展示最近 3 个）
    static var rollbackDirs: [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: appSupportDir, includingPropertiesForKeys: nil) else { return [] }
        return items.filter { $0.lastPathComponent.hasPrefix("rollback-") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    // MARK: 压缩 / 解压（ditto，对中文文件名最稳）

    private static func zipDir(_ src: URL, to dest: URL) throws {
        try? FileManager.default.removeItem(at: dest)
        let ok = runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", src.path, dest.path])
        guard ok else { throw ImportError.badZip }
    }

    private static func unzip(_ src: URL, to dest: URL) throws {
        let ok = runTool("/usr/bin/ditto", ["-x", "-k", src.path, dest.path])
        guard ok else { throw ImportError.badZip }
    }

    @discardableResult
    private static func runTool(_ path: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}
