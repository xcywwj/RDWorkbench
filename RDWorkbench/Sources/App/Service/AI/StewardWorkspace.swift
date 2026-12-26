// MARK: - 工作区文件层
//
// 把「人格 / 用户画像 / 长期记忆 / 技能」从数据库搬到可编辑的目录里，
// 目录结构与 hermes 的工作区保持一致：
//
//   ~/.rdworkbench_lw/
//     SOUL.md        —— 我是谁、怎么说话、边界在哪
//     USER.md        —— 服务对象是谁、偏好与工作方式
//     MEMORY.md      —— 需要长期记住的事实与决定
//     skills/*.md    —— 技能（frontmatter 描述元信息，正文是步骤）
//
// 这么做的好处：官方或社区产出的技能文件直接拷进 skills/ 就能用；
// 人设和记忆可以用任何编辑器改，改完下次启动生效。数据库仍然保留一份，
// 两边自动同步（文件改了以文件为准，库里新增的会导出成文件）。
//
// 分层：Service/AI 的文件层，唯一知道 ~/.rdworkbench_lw 目录结构的地方；UI 不直接拼路径。
// 维护注意：文档同步按「上次同步指纹」判断哪一侧改过（见 syncDocs），不是无脑文件优先；
// 页面保存必须走 save(_:_:store:)（文件 + 库 + 指纹一起写），只写库会在下次启动被旧文件覆盖。
// 一次同步跑在启动那一次，运行中改动靠页面上的「从文件重新载入」显式触发。

import Foundation
import AppKit

enum StewardWorkspace {

    enum Doc: String, CaseIterable, Identifiable {
        case soul = "SOUL.md"
        case user = "USER.md"
        case memory = "MEMORY.md"

        var id: String { rawValue }
        /// 库里的键名（与既有的 steward_docs 保持一致）
        var dbKey: String {
            switch self {
            case .soul: return "soul"
            case .user: return "user"
            case .memory: return "memory"
            }
        }
    }

    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".rdworkbench_lw")
    }
    static var skillsDir: URL { root.appendingPathComponent("skills") }

    /// 技能来源标签
    static func sourceLabel(_ source: String) -> String {
        switch source {
        case "auto": return "自动"
        case "file": return "文件"
        case "migrated": return "由 Agent 迁移"
        default: return "手动"
        }
    }

    static var rootPath: String { root.path.replacingOccurrences(of: "file://", with: "") }

    // MARK: 目录准备

    /// 返回目录是否可用：不可写时不报错（应用要能继续跑），但调用方可以据此提示「只存了库」
    @discardableResult
    static func ensureDirectory() -> Bool {
        let fm = FileManager.default
        if !fm.fileExists(atPath: root.path) {
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: skillsDir.path) {
            try? fm.createDirectory(at: skillsDir, withIntermediateDirectories: true)
        }
        return fm.fileExists(atPath: root.path)
    }

    // MARK: 同步：文件 ⇄ 数据库

    /// 启动时跑一次：文档按「文件优先」同步，技能双向合并
    @MainActor
    static func sync(store: Store) {
        ensureDirectory()
        syncDocs(store: store)
        syncSkills(store: store)
        migrateLegacyAgents(store: store)
    }

    // MARK: 一次性迁移：老 Agent → 技能库
    //
    // 早期做的那些「Agent」本质是一段固定提示词 + 输入模板（没有独立状态、没有循环、
    // 没有工具），跟技能库的职责完全重叠。现在内核只保留一个常驻 Agent（总管事），
    // 其余全部转成技能：对话里命中就自动跑，也能在技能库里手动执行，还能导出 .md 改。
    // 带采集命令的运维 Agent 不在此列——它们是「命令 + 分析」的组合，仍由运维页驱动。

    private struct LegacyRule {
        let name: String
        let summary: String
        let when: String
        let scope: String
        let tools: String
    }

    private static let legacyRules: [String: LegacyRule] = [
        "code-review": .init(name: "代码评审",
                             summary: "按严重级别出评审清单，并给合入结论",
                             when: "拿到提交记录或代码 diff，需要出评审意见时",
                             scope: "office", tools: ""),
        "weekly-summary": .init(name: "工作总结",
                                summary: "把原始材料整理成管理者可读的阶段总结",
                                when: "要汇总一段时间的进展、产出与风险时",
                                scope: "office", tools: ""),
        "planning": .init(name: "事务安排",
                          summary: "按紧急重要四象限排期，并指出资源冲突",
                          when: "待办太多、需要排出优先级和日程时",
                          scope: "office", tools: ""),
        "meeting-minutes": .init(name: "会议纪要",
                                 summary: "整理成 会议信息 / 议题结论 / 行动项 / 待确认",
                                 when: "有零散会议记录要整理成规范纪要时",
                                 scope: "office", tools: ""),
        "member-review": .init(name: "成员考核",
                               summary: "基于事实写成员考核草稿，不做人格评价",
                               when: "要给成员写周期考核草稿时",
                               scope: "office", tools: ""),
        "talk-coach": .init(name: "沟通教练",
                            summary: "复盘 1on1 谈话，给可直接使用的沟通话术",
                            when: "1on1 谈话后要复盘、或准备沟通开场时",
                            scope: "office", tools: ""),
        "talk-prep": .init(name: "沟通准备",
                           summary: "按沟通目的给目标、沟通点、开场话术与成效判断",
                           when: "要提前准备一次 1on1，想清楚谈什么、怎么开口时",
                           scope: "office", tools: ""),
        "talk-review": .init(name: "沟通复盘",
                             summary: "对照事前目标判断沟通成效，回收沟通点并定下一步",
                             when: "1on1 谈完，要判断这次谈得怎么样、还差什么时",
                             scope: "office", tools: ""),
        "resume-screen": .init(name: "简历评估",
                               summary: "简历初筛：匹配度打分 + 风险点 + 面试问题",
                               when: "收到简历要做初筛并准备面试问题时",
                               scope: "office", tools: ""),
        "mail-digest": .init(name: "邮件摘要",
                             summary: "今日邮件简报：必须处理 / 需要回复 / 可忽略",
                             when: "要快速过一遍新邮件、知道今天必须先处理什么时",
                             scope: "mail", tools: "sync_mail,read_mail"),
        "mail-classify": .init(name: "邮件分类",
                               summary: "把邮件归入 工作 / 通知 / 营销 / 告警 四类",
                               when: "需要给一批邮件打类别标签时",
                               scope: "mail", tools: "sync_mail,read_mail"),
        "mail-compose": .init(name: "撰写邮件",
                              summary: "按要点和语气写一封可直接发送的中文邮件",
                              when: "给了要点、需要成文的邮件正文时",
                              scope: "mail", tools: ""),
        "mail-send-assist": .init(name: "发送助理",
                                  summary: "发送时机判断 + 风险提示 + 未回复跟进话术",
                                  when: "邮件写好了，要判断什么时候发、怎么跟时",
                                  scope: "mail", tools: ""),
        "mail-qa": .init(name: "邮件问答",
                         summary: "只依据邮件内容回答，找不到就明说没有",
                         when: "想就邮件里的金额、期限、承诺提问时",
                         scope: "mail", tools: "sync_mail,read_mail")
    ]

    /// 返回本次迁移的条数（0 表示已迁移过或没有可迁的）
    @MainActor
    @discardableResult
    static func migrateLegacyAgents(store: Store) -> Int {
        // 运维 Agent 不在此列：它们是「采集命令 + 分析」的组合，仍由运维页驱动
        // 邮件 Agent 不迁：邮箱页的 MailAgentRunner 读的就是 agents 行（prompt/model/template 要能编辑），
        // 迁进技能库会出现「配置读 agents、界面在技能库」的双源，改了一边另一边不生效。
        let pool = store.agents.filter {
            $0.slug != "chief-steward" && $0.commands.isEmpty
                && $0.module != "ops" && $0.module != "mail"
                && $0.migrated == 0 && !$0.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !pool.isEmpty else { return 0 }

        var count = 0
        for a in pool {
            let rule = legacyRules[a.slug]
            var s = StewardSkill()
            s.slug = a.slug
            s.name = rule?.name ?? a.name
            s.summary = rule?.summary ?? (a.hint.isEmpty ? a.category : a.hint)
            s.whenToUse = rule?.when ?? ""
            s.steps = a.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            s.scope = rule?.scope ?? (a.module == "mail" ? "mail" : (a.module == "ops" ? "ops" : "office"))
            s.tools = rule?.tools ?? ""
            s.source = "migrated"
            store.saveSkill(s, overwriteExec: true)
            writeSkill(s)
            store.markAgentMigrated(a.id)
            count += 1
        }
        return count
    }

    // MARK: 文档指纹（文件 ⇄ 库的三方比对）
    //
    // 只靠「文件存在就以文件为准」会丢库里的改动：页面保存只写库、或文件写入失败时，
    // 下次启动旧文件就把库盖掉了。这里在 meta 表里记「上次同步时文件是什么、库是什么」
    // 的指纹（不改表结构），同步时判断哪一侧真的变过：
    //   - 只有文件变了（外部编辑器改）→ 文件覆盖库
    //   - 只有库变了（上次文件写失败 / 库被直接改过）→ 库补写文件
    //   - 两边都变 → 文件优先（外部编辑意图明确），库版本另存一份 .db-bak 兜底

    private static func hash(_ text: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in text.utf8 { h ^= UInt64(b); h = h &* 0x100_0000_01b3 }
        return String(h, radix: 16)
    }

    private static func fileHashKey(_ doc: Doc) -> String { "steward_doc_file_\(doc.dbKey)" }
    private static func dbHashKey(_ doc: Doc) -> String { "steward_doc_db_\(doc.dbKey)" }

    /// 库里这份文档的 updated_at（首次同步时判断哪一侧更新用）
    private static func storedUpdatedAt(_ doc: Doc) -> String {
        DB.shared.query("SELECT updated_at FROM steward_docs WHERE key=?", [doc.dbKey]).first?["updated_at"] ?? ""
    }

    private static func fileModifiedAt(_ doc: Doc) -> Date? {
        let url = root.appendingPathComponent(doc.rawValue)
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static func recordFile(_ doc: Doc, _ text: String) { DB.shared.metaSet(fileHashKey(doc), hash(text)) }
    private static func recordDB(_ doc: Doc, _ text: String) { DB.shared.metaSet(dbHashKey(doc), hash(text)) }

    /// 记下磁盘上实际是什么（写成功后的内容，或写失败时的旧内容/缺失）
    private static func recordCurrentFile(_ doc: Doc) {
        let url = root.appendingPathComponent(doc.rawValue)
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            recordFile(doc, text)
        } else {
            DB.shared.metaSet(fileHashKey(doc), "absent")
        }
    }

    @discardableResult
    private static func writeFile(_ doc: Doc, _ text: String) -> Bool {
        (try? text.write(to: root.appendingPathComponent(doc.rawValue), atomically: true, encoding: .utf8)) != nil
    }

    @MainActor
    private static func syncDocs(store: Store) {
        // 磁盘上只有一套 SOUL/USER/MEMORY.md，对应「个人」空间；
        // 其他单位的人设文档只存库（key 带空间前缀），不参与文件同步，避免把个人记忆写进单位空间。
        guard store.currentOrgId == store.personalOrgId else { return }
        for doc in Doc.allCases {
            let url = root.appendingPathComponent(doc.rawValue)
            let fileText = (try? String(contentsOf: url, encoding: .utf8))
                .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            let dbText = store.doc(doc.dbKey)
            let recordedFile = DB.shared.metaGet(fileHashKey(doc))
            let recordedDB = DB.shared.metaGet(dbHashKey(doc))

            guard let file = fileText else {
                // 文件缺失 / 为空：库为准导出成文件；库也空就落默认文案
                let seed = dbText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultContent(doc) : dbText
                if dbText.isEmpty, !seed.isEmpty { store.setDoc(doc.dbKey, seed) }
                if writeFile(doc, seed) {
                    recordFile(doc, seed)
                    recordDB(doc, seed)
                } else if recordedDB == nil, !seed.isEmpty {
                    recordDB(doc, seed)
                }
                continue
            }

            let fileChanged = recordedFile != hash(file)
            let dbChanged = recordedDB != hash(dbText)
            // 首次用指纹同步（从只有「文件优先」的旧版本升级上来）：meta 里没有基线，
            // 用「库 updated_at vs 文件 mtime」判谁更新，避免把页面里较新的修改冲掉；
            // 时间接近（<2 分钟）时按老规矩文件优先。
            if recordedFile == nil, recordedDB == nil, !dbText.isEmpty, dbText != file {
                let dbAt = DateUtil.parse(storedUpdatedAt(doc)) ?? Date.distantPast
                let fileAt = fileModifiedAt(doc) ?? Date.distantPast
                if dbAt.timeIntervalSince(fileAt) > 120 {
                    if writeFile(doc, dbText) { recordFile(doc, dbText) }
                    recordDB(doc, dbText)
                    continue
                }
            }
            if fileChanged {
                if dbChanged, recordedDB != nil, dbText != file {
                    // 两边都改过：文件优先，但先把库版本留一份，避免静默丢改动
                    try? dbText.write(to: root.appendingPathComponent(doc.rawValue + ".db-bak"),
                                      atomically: true, encoding: .utf8)
                }
                if file != dbText { store.setDoc(doc.dbKey, file) }
                recordFile(doc, file)
                recordDB(doc, file)
            } else if dbChanged {
                // 文件没动、库更新过（典型：上次保存时文件写入失败）→ 以库为准补写文件
                if writeFile(doc, dbText) { recordFile(doc, dbText) }
                recordDB(doc, dbText)
            } else if dbText != file {
                // 指纹各自对得上却内容不同（例如文件写失败后记下了旧文件指纹）：
                // 库是改过的那一侧，补写文件；写不进去就下次启动再试，绝不拿旧文件盖库
                if writeFile(doc, dbText) { recordFile(doc, dbText) }
            }
        }
    }

    static func defaultContent(_ doc: Doc) -> String {
        switch doc {
        case .soul: return StewardDocs.defaultSoul
        case .user: return StewardDocs.defaultUser
        case .memory: return StewardDocs.defaultMemory
        }
    }

    /// 保存文档：文件、库、同步指纹一起写。
    /// 返回文件是否写成功——库一定写成功；文件写失败时页面提示「只存了库」，
    /// 下次启动同步会用库把文件补回来（而不是被旧文件反向覆盖）。
    @MainActor
    @discardableResult
    static func save(_ doc: Doc, _ text: String, store: Store) -> Bool {
        ensureDirectory()
        let fileOK = writeFile(doc, text)
        store.setDoc(doc.dbKey, text)
        recordDB(doc, text)
        if fileOK { recordFile(doc, text) } else { recordCurrentFile(doc) }
        return fileOK
    }

    // MARK: 记忆条目

    /// 手动记忆（用户明确「记住这个」）追加进 MEMORY.md，方便在编辑器里统一维护。
    /// 自动抽取的记忆不走这里（只进 steward_memories 表，由 StewardMemories.pick 按相关度注入）：
    /// 同一句在文档和表里各存一份，删了表里的文档里还在，下次启动文件优先又会被灌回上下文。
    static func appendMemory(kind: String, content: String) {
        ensureDirectory()
        let url = root.appendingPathComponent(Doc.memory.rawValue)
        let onDisk = try? String(contentsOf: url, encoding: .utf8)
        // 文件不存在时以库里的 MEMORY 文档为底稿：以前这里从空模板重新起一份，
        // 下一次启动「文件优先」就把用户改过的 MEMORY 文档整个盖掉了。
        let base: String
        if let disk = onDisk, !disk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base = disk
        } else {
            let stored = DB.shared.query("SELECT content FROM steward_docs WHERE key='memory'").first?["content"] ?? ""
            base = stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? StewardDocs.defaultMemory : stored
        }
        let normContent = StewardMemories.normalize(content)
        if !normContent.isEmpty, StewardMemories.normalize(base).contains(normContent) {
            // 已经记过：文件缺失时把库里这句补回文件，保持两边同版本
            if onDisk == nil { writeMemoryDoc(base) }
            return
        }
        let line = "- \(DateUtil.now()) · \(StewardMemories.kindLabel(kind))：\(content)"
        writeMemoryDoc(base.trimmingCharacters(in: .whitespacesAndNewlines) + "\n" + line + "\n")
    }

    /// 删掉一条记忆时同步清理 MEMORY.md 里对应的行：
    /// 只删表不删文档，下次启动文件优先会把删掉的记忆当文档内容又灌回上下文。
    @MainActor
    static func removeMemory(content: String, store: Store) {
        let norm = StewardMemories.normalize(content)
        guard !norm.isEmpty else { return }
        let disk = (try? String(contentsOf: root.appendingPathComponent(Doc.memory.rawValue), encoding: .utf8))
            ?? store.doc(Doc.memory.dbKey)
        let lines = disk.components(separatedBy: "\n")
        let kept = lines.filter { !StewardMemories.normalize($0).contains(norm) }
        guard kept.count != lines.count else { return }
        let text = kept.joined(separator: "\n")
        let fileOK = writeFile(.memory, text)
        store.setDoc(Doc.memory.dbKey, text)
        recordDB(.memory, text)
        if fileOK { recordFile(.memory, text) } else { recordCurrentFile(.memory) }
    }

    /// 写 MEMORY.md 并同步库里的 memory 文档（两边永远同版本）。
    /// 文件写失败也要落库：宁可只有一份，也不要两个不同版本互相覆盖。
    private static func writeMemoryDoc(_ text: String) {
        let fileOK = writeFile(.memory, text)
        DB.shared.run("INSERT INTO steward_docs(key,content,updated_at) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET content=excluded.content, updated_at=excluded.updated_at",
                      ["memory", text, DateUtil.now()])
        recordDB(.memory, text)
        if fileOK { recordFile(.memory, text) } else { recordCurrentFile(.memory) }
    }

    // MARK: 技能文件

    // MARK: 技能文件（兼容 hermes 布局）

    /// 单个技能文件的大小上限：技能文件是外部输入，按敌意数据处理
    private static let maxSkillFileBytes = 1024 * 1024
    /// 一次导入最多扫多少个条目（防超深/超宽目录）
    private static let maxBundleEntries = 500
    /// 顶层这些文件不是技能（社区包/仓库里常带），扫描时直接跳过
    private static let ignoredSkillFiles: Set<String> = [
        "readme.md", "changelog.md", "license.md", "contributing.md", "install.md",
    ]

    /// skills/ 目录里的技能：
    /// - 平铺格式：`skills/<name>.md`（本工程导出的样子）
    /// - hermes 格式：`skills/<分类>/<技能>/SKILL.md`（官方/社区技能包的样子，最多下探 3 层）
    static func fileSkills() -> [StewardSkill] {
        let fm = FileManager.default
        var out: [StewardSkill] = []
        var seen = Set<String>()
        for url in skillFileURLs() {
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int, size <= maxSkillFileBytes,
                  let text = try? String(contentsOf: url, encoding: .utf8),
                  let skill = parseSkill(text, fallbackName: fallbackName(for: url)) else { continue }
            // 同一技能在多处出现（比如既有平铺导出又有 hermes 目录）时只取第一份
            if seen.insert(skill.name).inserted { out.append(skill) }
        }
        return out
    }

    /// 扫描技能目录，返回所有技能文档的 URL（按路径排序，保证同步顺序稳定）
    static func skillFileURLs() -> [URL] {
        let fm = FileManager.default
        guard let top = try? fm.contentsOfDirectory(
            at: skillsDir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for url in top {
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true { continue }
            if vals?.isDirectory == true {
                out.append(contentsOf: collectSkillDocs(in: url, depth: 0))
            } else if isSkillDoc(url), !ignoredSkillFiles.contains(url.lastPathComponent.lowercased()) {
                out.append(url)
            }
        }
        return out.sorted { $0.path < $1.path }
    }

    private static func collectSkillDocs(in dir: URL, depth: Int) -> [URL] {
        guard depth <= 2 else { return [] }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]) else { return [] }
        // hermes 约定：目录里有 SKILL.md 就是技能本体，scripts/ 等子目录不再当技能扫
        if let skill = items.first(where: { $0.lastPathComponent.lowercased() == "skill.md" }) {
            return [skill]
        }
        var out: [URL] = []
        for item in items {
            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if vals?.isSymbolicLink == true { continue }
            if vals?.isDirectory == true { out.append(contentsOf: collectSkillDocs(in: item, depth: depth + 1)) }
        }
        return out
    }

    static func isSkillDoc(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "md" || ext == "markdown"
    }

    /// 文件名兜底：hermes 的 `SKILL.md` 用所在目录名当技能名
    static func fallbackName(for url: URL) -> String {
        let base = url.deletingPathExtension().lastPathComponent
        if base.lowercased() == "skill" { return url.deletingLastPathComponent().lastPathComponent }
        return base
    }

    // MARK: 从外部导入技能（hermes / 社区包 / 单个 .md）

    /// 把一个技能目录或 .md 文件复制进 `~/.rdworkbench_lw/skills/`，随后调用方再 `sync(store:)` 入库。
    /// - 支持 hermes 布局：`<技能>/SKILL.md`、`<分类>/<技能>/SKILL.md`，也支持平铺的多个 .md
    /// - 只复制 Markdown（技能正文）；hermes 的 scripts/ 本机执行不了，复制过来也没用
    /// - 返回 (复制个数, 跳过原因)；目录里找不到 .md 时 copied=0 并给原因
    @discardableResult
    static func importSkillBundle(from source: URL) -> (copied: Int, skipped: [String]) {
        let fm = FileManager.default
        ensureDirectory()
        var copied = 0
        var skipped: [String] = []
        var entries = 0

        func collect(_ dir: URL, rel: String, into: inout [(URL, String)]) {
            guard entries < maxBundleEntries,
                  let items = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]) else { return }
            for item in items {
                entries += 1
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if vals?.isSymbolicLink == true { continue }   // 不跟随符号链接（防止拷到目录外）
                let childRel = rel.isEmpty ? item.lastPathComponent : rel + "/" + item.lastPathComponent
                if vals?.isDirectory == true {
                    collect(item, rel: childRel, into: &into)
                } else if isSkillDoc(item), !ignoredSkillFiles.contains(item.lastPathComponent.lowercased()) {
                    into.append((item, childRel))
                }
            }
        }

        let isDir = (try? source.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory
            ?? source.hasDirectoryPath
        if isDir {
            var docs: [(URL, String)] = []
            collect(source, rel: "", into: &docs)
            guard !docs.isEmpty else {
                return (0, ["「\(source.lastPathComponent)」里没有找到 Markdown 技能文件"])
            }
            let root = skillsDir.appendingPathComponent(source.lastPathComponent)
            if fm.fileExists(atPath: root.path) { try? fm.removeItem(at: root) }
            for (url, rel) in docs {
                let attrs = try? fm.attributesOfItem(atPath: url.path)
                if let size = attrs?[.size] as? Int, size > maxSkillFileBytes {
                    skipped.append("\(rel)：超过 1MB")
                    continue
                }
                let target = root.appendingPathComponent(rel)
                do {
                    try fm.createDirectory(at: target.deletingLastPathComponent(),
                                           withIntermediateDirectories: true)
                    try fm.copyItem(at: url, to: target)
                    copied += 1
                } catch {
                    skipped.append("\(rel)：\(error.localizedDescription)")
                }
            }
        } else {
            guard isSkillDoc(source) else {
                return (0, ["只支持 .md 技能文件，或包含 SKILL.md 的目录"])
            }
            let attrs = try? fm.attributesOfItem(atPath: source.path)
            if let size = attrs?[.size] as? Int, size > maxSkillFileBytes {
                return (0, ["文件超过 1MB"])
            }
            let target = skillsDir.appendingPathComponent(source.lastPathComponent)
            do {
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.copyItem(at: source, to: target)
                copied = 1
            } catch {
                skipped.append("\(source.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        return (copied, skipped)
    }

    /// 解析技能文件：本工程格式与 hermes / Claude-Code 风格的 SKILL.md 都能认
    ///
    /// 兼容点（hermes 官方格式见 hermes-agent 的 creating-skills 文档）：
    /// - frontmatter 的未知键一律忽略（version / author / license / platforms / metadata / required_* 等）
    /// - `name: "xxx"` 这种引号取值会去引号；`description: >-` 这类块标量会合并成一行
    /// - 名称兜底顺序：frontmatter.name → 正文一级标题 → 文件名/目录名（SKILL.md 用目录名）
    /// - 场景兜底：frontmatter 的 when / when_to_use / trigger → 正文 `## When to Use`/`## 何时使用` 段
    /// - 动作白名单：tools / allowed-tools / allowed_tools（hermes 声明的是它自己的工具名，
    ///   落到本机只保留我们认识的 6 个只读动作，其余在执行时被过滤）
    static func parseSkill(_ text: String, fallbackName: String) -> StewardSkill? {
        let parsed = parseFrontmatter(text)
        let meta = parsed.meta
        let body = parsed.body

        let rawName = metaValue(meta, ["name"]) ?? firstHeading(body) ?? fallbackName
        let name = cleanSkillName(rawName)
        guard !name.isEmpty else { return nil }

        var s = StewardSkill()
        s.name = name
        s.slug = StewardDocs.slugify(name)
        s.summary = metaValue(meta, ["description", "summary", "desc"]) ?? ""
        s.whenToUse = metaValue(meta, ["when", "when_to_use", "when-to-use", "trigger", "triggers"])
            ?? sectionParagraph(body, headings: ["when to use", "when to use?", "何时使用", "适用场景"])
            ?? ""
        s.scope = metaValue(meta, ["scope", "category", "domain"]).flatMap { value -> String? in
            let l = value.lowercased()
            return ["mail", "ops", "office", "general"].contains(l) ? l : nil
        } ?? StewardDocs.inferScope(name: name, when: s.whenToUse, steps: body)
        s.tools = metaValue(meta, ["tools", "allowed-tools", "allowed_tools", "allowedtools"]) ?? ""
        s.template = metaValue(meta, ["template"]) ?? ""
        s.steps = body.trimmingCharacters(in: .whitespacesAndNewlines)
        s.source = "file"
        return s
    }

    /// 极简 YAML frontmatter 解析：只收顶层 `key: value`，支持引号与块标量，未知/嵌套键忽略
    static func parseFrontmatter(_ text: String) -> (meta: [String: String], body: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return ([:], text) }

        var meta: [String: String] = [:]
        var i = 1
        while i < end {
            let line = lines[i]
            defer { i += 1 }
            // 只认顶层键（缩进行属于嵌套结构，忽略）
            guard let first = line.first, first != " ", first != "\t", first != "-",
                  let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            // 块标量：`|` / `>` 后面跟着缩进的多行
            if value == "|" || value == "|-" || value == "|+" || value == ">" || value == ">-" || value == ">+" {
                let folded = value.hasPrefix(">")
                var parts: [String] = []
                var j = i + 1
                while j < end {
                    let l = lines[j]
                    guard l.isEmpty || l.first == " " || l.first == "\t" else { break }
                    parts.append(l.trimmingCharacters(in: .whitespaces))
                    j += 1
                }
                value = folded ? parts.joined(separator: " ") : parts.joined(separator: "\n")
                i = j - 1
            }
            if !key.isEmpty { meta[key] = stripWrappingQuotes(value) }
        }
        let body = end + 1 < lines.count ? lines[(end + 1)...].joined(separator: "\n") : ""
        return (meta, body)
    }

    private static func metaValue(_ meta: [String: String], _ keys: [String]) -> String? {
        for k in keys {
            if let v = meta[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v }
        }
        return nil
    }

    private static func stripWrappingQuotes(_ s: String) -> String {
        let t = s
        if t.count >= 2, let f = t.first, let l = t.last, (f == "\"" || f == "'"), f == l {
            return String(t.dropFirst().dropLast())
        }
        return t
    }

    /// 名称清洗：去引号；纯 ASCII 的 `my-skill` / `my_skill` 转成更好读的 `my skill`
    private static func cleanSkillName(_ raw: String) -> String {
        var s = stripWrappingQuotes(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == " ") }) {
            s = s.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            s = s.split(separator: " ").joined(separator: " ")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 正文一级标题（hermes SKILL.md 的 `# Skill Title`）
    private static func firstHeading(_ body: String) -> String? {
        for line in body.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("# "), !t.hasPrefix("## ") { return String(t.dropFirst(2)) }
        }
        return nil
    }

    /// 正文中某个二级标题下的第一段（用于 hermes 的「## When to Use」）
    private static func sectionParagraph(_ body: String, headings: [String]) -> String? {
        let lines = body.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { line in
            let t = line.trimmingCharacters(in: .whitespaces).lowercased()
            guard t.hasPrefix("## ") else { return false }
            let title = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            return headings.contains(title)
        }) else { return nil }
        var collected: [String] = []
        for line in lines[(start + 1)...] {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") { break }
            if t.isEmpty {
                if !collected.isEmpty { break }
                continue
            }
            collected.append(t)
            if collected.joined(separator: " ").count > 120 { break }
        }
        let text = collected.joined(separator: " ")
        return text.isEmpty ? nil : String(text.prefix(160))
    }


    // MARK: 文件 ⇄ 库同步

    @MainActor
    private static func syncSkills(store: Store) {
        ensureDirectory()
        // 1) 文件 → 库：目录里新加的技能进库（同名覆盖执行配置）
        //    按「名称」匹配已有技能复用 slug，避免同一技能每次启动都多出一行
        var seen = Set<String>()
        for skill in fileSkills() {
            var s = skill
            if let exist = store.stewardSkills.first(where: { $0.name == s.name }) {
                s.slug = exist.slug
                s.id = exist.id
                s.source = exist.source   // 已入库的保留来源（migrated / manual 不被文件覆盖）
                s.allowLocal = exist.allowLocal   // 文件同步不撤销本机执行授权（授权只在技能库手动勾选）
            } else {
                s.source = "file"
            }
            store.saveSkill(s, overwriteExec: true)
            seen.insert(s.slug)
        }
        // 2) 库 → 文件：库里自己沉淀的技能导出一份，方便在编辑器里改
        for s in store.stewardSkills where !seen.contains(s.slug) {
            let url = skillsDir.appendingPathComponent(s.slug + ".md")
            if !FileManager.default.fileExists(atPath: url.path) { writeSkill(s) }
        }
    }

    static func writeSkill(_ s: StewardSkill) {
        ensureDirectory()
        let name = s.slug.isEmpty ? StewardDocs.slugify(s.name) : s.slug
        let url = skillsDir.appendingPathComponent(name + ".md")
        try? render(s).write(to: url, atomically: true, encoding: .utf8)
    }

    /// 渲染成技能文件：frontmatter 元信息 + 正文步骤（与 hermes 的 SKILL.md 同构，可直接互拷）
    static func render(_ s: StewardSkill) -> String {
        """
        ---
        name: \(s.name)
        description: \(s.summary)
        when: \(s.whenToUse)
        scope: \(s.scope.isEmpty ? "general" : s.scope)
        tools: \(s.tools)
        template: \(s.template)
        ---

        \(s.steps)
        """
    }

    // MARK: 界面辅助

    static func reveal(path: String) {
        NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: root.path)
    }
}
