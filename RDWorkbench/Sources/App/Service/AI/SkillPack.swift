// MARK: - 技能包（导出 / 导入 / 分享）
//
// 把技能库里的一条或全部技能打成一个可分享的 .zip：
//
//   manifest.json     —— 格式版本 + 每个技能的元数据（slug/name/when/scope/tools/template/enabled/uses）
//   skills/<slug>.md  —— 与 ~/.rdworkbench_lw/skills/*.md 完全一致的技能文件（frontmatter + 步骤正文）
//   README.md         —— 这个包是什么、怎么导入（可选）
//
// 导入时：压缩包体检（体积 / 条目路径）→ 校验 manifest → 包内同名条目合并 → 逐条 upsert
// （新技能 slug 归一到 name 哈希，匹配已有技能的顺序：rawSlug → 归一 slug → 技能名）
// → tools 只保留系统认识的「只读动作白名单」→ template 指向本机不存在的 Agent 时清空并提示
// → 同时写数据库与 ~/.rdworkbench_lw/skills/ 文件。
//
// 打包 / 解包复用 BackupService 的做法：/usr/bin/ditto，不引第三方依赖。
// 这里全部是不依赖 UI 的静态方法，CLI（AppShell）与技能库界面共用同一套逻辑。
//
// 分层：Service/AI 的「技能分发」层。维护注意：
// - 改了包内结构/字段就要抬 formatVersion，并在导入侧保留旧版本的兼容分支；
// - 包是外部输入：路径越界、符号链接、越权动作、超大文件/超多条目都要当敌意数据处理，不能只信 manifest；
// - 落库与写文件必须成对（Store.saveSkill + StewardWorkspace.writeSkill），否则工作区会缺文件。

import Foundation

/// 一次技能包导入的结构化结果（字段与 CLI / UI 共用；summary 供一行提示）
struct SkillPackResult {
    var added: Int = 0
    var updated: Int = 0
    /// 包内同名条目被合并掉的条数（合并后只导一条：保留先出现的非空字段，后面的补空）
    var merged: Int = 0
    var skipped: Int = 0
    var rejectedTools: [String] = []
    /// 导入成功、但需要用户知道的提示（如绑定的模板本机不存在已取消绑定）
    var warnings: [String] = []
    var errors: [String] = []
    var manifestVersion: Int = 1

    /// 真正落库的条数（新增 + 更新）
    var imported: Int { added + updated }
    /// 有没有需要用户注意的内容（越权动作 / 提示 / 错误 / 跳过）
    var hasProblems: Bool { !rejectedTools.isEmpty || !errors.isEmpty || !warnings.isEmpty || skipped > 0 }

    /// 一行摘要：UI 提示和 CLI 打印共用，避免两处各写一套文案
    var summary: String {
        var s = "新增 \(added) 个，更新 \(updated) 个"
        if merged > 0 { s += "，合并 \(merged) 条同名" }
        s += "，跳过 \(skipped) 个"
        if !rejectedTools.isEmpty { s += "，丢弃 \(rejectedTools.count) 个越权动作" }
        if !warnings.isEmpty { s += "，\(warnings.count) 条提示" }
        if !errors.isEmpty { s += "，\(errors.count) 条问题" }
        return s
    }
}

/// 技能包的错误：都会给出可读中文原因（CLI 可直接打印 error.localizedDescription）
enum SkillPackError: LocalizedError {
    case emptySelection
    case badDestination(String)
    case destinationIsDirectory(String)
    case zipFailed(String)
    case unzipFailed(String)
    case manifestMissing
    case manifestInvalid(String)
    case unsupportedFormat(Int)
    case emptyPack

    var errorDescription: String? {
        switch self {
        case .emptySelection:
            return "没有可导出的技能（技能库为空，或本次没有勾选任何技能）"
        case .badDestination(let p):
            return "导出路径无效（需要以 .zip 结尾）：\(p)"
        case .destinationIsDirectory(let p):
            return "导出路径是一个目录，需要指定 .zip 文件：\(p)"
        case .zipFailed(let why):
            return "技能包打包失败：\(why)"
        case .unzipFailed(let why):
            return "技能包无法解压，文件可能已损坏：\(why)"
        case .manifestMissing:
            return "不是技能包（缺少 manifest.json）"
        case .manifestInvalid(let why):
            return "技能包 manifest.json 不合法：\(why)"
        case .unsupportedFormat(let v):
            return "技能包格式版本 \(v) 不受支持（当前支持 \(SkillPack.formatVersion)），请升级应用或让分享者重新导出"
        case .emptyPack:
            return "技能包里没有任何技能"
        }
    }
}

enum SkillPack {

    /// manifest 格式版本：以后字段有变化时靠它做兼容判断
    static let formatVersion = 1
    static let appName = "RDWorkbench"

    // 外部输入的上限：技能包是别人给的文件，必须当敌意数据看（zip 炸弹 / 巨型 manifest / 清空磁盘）
    private static let maxPackBytes = 64 * 1024 * 1024        // 压缩包体积
    private static let maxUnpackedBytes = 256 * 1024 * 1024   // 解包后总体积
    private static let maxEntries = 2_000                      // 包内文件条目数
    private static let maxSkills = 500                         // 一次导入的技能条数
    private static let maxSkillFileBytes = 1024 * 1024         // 单个 .md 文件
    private static let maxStepsChars = 200_000                 // 单条技能正文长度
    private static let maxNameChars = 120                      // 技能名长度

    /// 对外类型别名：`SkillPack.Result` 与 `SkillPackResult` 是同一个类型
    typealias Result = SkillPackResult

    /// 只读动作白名单：直接复用技能执行器的动作目录，避免两处各维护一份。
    /// 技能允许声明的动作：普通只读白名单 + 本机动作（本机动作执行仍受全局开关与技能 allowLocal 约束）
    static var allowedTools: Set<String> { Set(StewardTools.skillKinds + StewardTools.localKinds) }

    // MARK: - 导出

    /// 导出指定技能到 `url`（必须以 .zip 结尾），返回打包条数。
    /// 失败抛 `SkillPackError`（或其他文件系统错误），不会留下半成品 zip。
    @discardableResult
    static func export(skills: [StewardSkill], to url: URL,
                       includeReadme: Bool = true) throws -> Int {
        let fm = FileManager.default
        let selected = dedupe(skills)
        guard !selected.isEmpty else { throw SkillPackError.emptySelection }
        guard url.pathExtension.lowercased() == "zip" else {
            throw SkillPackError.badDestination(url.path)
        }

        // 先在一级临时目录里拼好再打包：ditto 只认「目录 → zip」，
        // 而且这样中途失败时不会在用户选的目标路径留下半个包（defer 负责清现场）。
        let staging = fm.temporaryDirectory
            .appendingPathComponent("wb-skillpack-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6))",
                                    isDirectory: true)
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        let skillsDir = staging.appendingPathComponent("skills", isDirectory: true)
        try fm.createDirectory(at: skillsDir, withIntermediateDirectories: true)

        var entries: [[String: Any]] = []
        var usedFiles = Set<String>()
        for skill in selected {
            // 文件名用 slug（与工作区一致）；极端情况下重名加序号，保证包内 .md 不互相覆盖
            let base = safeSlug(skill.slug.isEmpty ? StewardDocs.slugify(skill.name) : skill.slug,
                                fallbackName: skill.name)
            var file = base
            var n = 2
            while usedFiles.contains(file.lowercased()) {
                file = "\(base)-\(n)"
                n += 1
            }
            usedFiles.insert(file.lowercased())

            // 与工作区完全同一套渲染：人可读，解压后直接放进 ~/.rdworkbench_lw/skills 就能用
            let text = StewardWorkspace.render(skill)
            do {
                try text.write(to: skillsDir.appendingPathComponent(file + ".md"),
                               atomically: true, encoding: .utf8)
            } catch {
                throw SkillPackError.zipFailed("写入 skills/\(file).md 失败：\(error.localizedDescription)")
            }
            entries.append(manifestEntry(skill, file: file + ".md"))
        }

        let manifest: [String: Any] = [
            "format": formatVersion,
            "app": appName,
            "kind": "skill-pack",
            "createdAt": DateUtil.now(),
            "count": entries.count,
            "skills": entries,
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: staging.appendingPathComponent("manifest.json"))
        } catch {
            throw SkillPackError.zipFailed("写入 manifest.json 失败：\(error.localizedDescription)")
        }
        if includeReadme {
            do {
                try readme(count: entries.count).write(to: staging.appendingPathComponent("README.md"),
                                                       atomically: true, encoding: .utf8)
            } catch {
                throw SkillPackError.zipFailed("写入 README.md 失败：\(error.localizedDescription)")
            }
        }

        try zip(contentsOf: staging, to: url)
        return entries.count
    }

    /// 导出库里全部技能（默认只导启用的，与「分享能用的技能」语义一致）。
    /// CLI `--skill-pack-export=<zip>` 直接用这个。
    @discardableResult
    static func exportAll(from store: Store, to url: URL,
                          enabledOnly: Bool = true, includeReadme: Bool = true) throws -> Int {
        let pool = enabledOnly ? store.stewardSkills.filter { $0.enabled == 1 } : store.stewardSkills
        return try export(skills: pool, to: url, includeReadme: includeReadme)
    }

    /// 按 slug 或技能名挑选导出（UI 里「导出选中技能」用）
    @discardableResult
    static func export(slugs: [String], from store: Store, to url: URL,
                       includeReadme: Bool = true) throws -> Int {
        let wanted = Set(slugs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        guard !wanted.isEmpty else { throw SkillPackError.emptySelection }
        let pool = store.stewardSkills.filter { wanted.contains($0.slug) || wanted.contains($0.name) }
        guard !pool.isEmpty else { throw SkillPackError.emptySelection }
        return try export(skills: pool, to: url, includeReadme: includeReadme)
    }

    // MARK: - 导入

    /// 导入技能包：压缩包体检 → 校验 manifest → 包内同名合并 → 逐条 upsert → 写工作区 .md。
    /// 单个技能的错误不中断整包（记进 result.errors / result.skipped）；
    /// 包本身不合法（不是 zip、manifest 缺失/版本不对、路径越界）才抛 `SkillPackError`。
    ///
    /// 覆盖策略：按 slug 匹配已有技能（rawSlug → 归一后的 slug → 名称兜底），同名直接更新并计入 `updated`；
    /// 包里为空的字段不会把库里已有的内容清空；保留库里原有的 uses 计数（本机统计不该被别人的包覆盖）；
    /// enabled 只有在 manifest 明确给出时才按包里设置；新增技能默认启用。
    ///
    /// 安全边界：技能正文（steps）本质就是提示词，里面的指令无法静态判定善恶——真正的防线在执行期，
    /// SkillRunner 只放行 StewardTools 目录里的只读动作，写入类动作即使被诱导也会被拦下并留痕。
    static func importPack(from url: URL, into store: Store) throws -> SkillPackResult {
        let fm = FileManager.default
        var result = SkillPackResult()

        // 0) 压缩包体检：体积 + 条目清单。解包前就挡掉 `../`，因为 ditto 解包过程中可能已经写出去了，
        //    事后再校验只能算补救，所以先读清单。
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        if let size = (attrs?[.size] as? Int64), size <= 0 {
            throw SkillPackError.unzipFailed("文件为空")
        }
        if let size = (attrs?[.size] as? Int64), size > Int64(maxPackBytes) {
            throw SkillPackError.unzipFailed("技能包过大（\(size / 1024 / 1024) MB，上限 \(maxPackBytes / 1024 / 1024) MB）")
        }
        try preflightZip(url)

        let tmp = fm.temporaryDirectory
            .appendingPathComponent("wb-skillpack-import-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6))",
                                    isDirectory: true)
        try? fm.removeItem(at: tmp)
        defer { try? fm.removeItem(at: tmp) }
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        try unzip(url, to: tmp)
        try ensureSafeLayout(tmp)

        // 1) manifest 定位与校验
        let packRoot = try manifestDirectory(in: tmp)
        let manifestURL = packRoot.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw SkillPackError.manifestInvalid("不是合法的 JSON 对象")
        }
        guard let fmt = intValue(obj["format"]) else {
            throw SkillPackError.manifestInvalid("缺少 format 字段")
        }
        guard fmt == formatVersion else { throw SkillPackError.unsupportedFormat(fmt) }
        let app = stringValue(obj["app"])
        guard app == appName else {
            throw SkillPackError.manifestInvalid("app 是「\(app.isEmpty ? "（空）" : app)」，不是 \(appName) 技能包")
        }
        result.manifestVersion = fmt

        guard let entries = obj["skills"] as? [[String: Any]] else {
            throw SkillPackError.manifestInvalid("缺少 skills 列表（完整备份包不能当技能包导入）")
        }
        guard !entries.isEmpty else { throw SkillPackError.emptyPack }
        guard entries.count <= maxSkills else {
            throw SkillPackError.manifestInvalid("技能条数过多（\(entries.count) 个，上限 \(maxSkills)）")
        }

        if let declared = intValue(obj["count"]), declared != entries.count {
            result.errors.append("manifest 记录 \(declared) 个技能，实际列出 \(entries.count) 个，已按实际条目处理")
        }

        // 2) 包内 .md 索引（skills/ 可能不存在：纯 manifest 包也允许，正文从 manifest.steps 取）
        let fileIndex = markdownIndex(in: packRoot.appendingPathComponent("skills", isDirectory: true))

        // 3) 包内同名条目先合并：同一技能被拆成多条时只导一条（与落库更新同一原则：保留已有、补空字段）
        let (importEntries, mergedCount) = mergeEntriesByName(entries)
        result.merged = mergedCount

        // 4) 逐条落库（归一后的 slug 仍可能撞车，撞了就加序号，别把两条技能揉成一条）
        var usedSlugs = Set<String>()
        for (idx, entry) in importEntries.enumerated() {
            do {
                let one = try importOne(entry: entry, packRoot: packRoot, fileIndex: fileIndex,
                                        usedSlugs: &usedSlugs, store: store)
                if one.isNew { result.added += 1 } else { result.updated += 1 }
                result.rejectedTools.append(contentsOf: one.rejectedTools)
                result.warnings.append(contentsOf: one.warnings)
            } catch let skip as SkipReason {
                result.skipped += 1
                result.errors.append("第 \(idx + 1) 条已跳过：\(skip.reason)")
            } catch {
                result.skipped += 1
                result.errors.append("第 \(idx + 1) 条导入失败：\(error.localizedDescription)")
            }
        }
        return result
    }

    // MARK: - 导入：单条处理

    private struct Imported {
        var isNew = true
        var rejectedTools: [String] = []
        var warnings: [String] = []
    }

    private struct SkipReason: Error {
        let reason: String
    }

    private static func importOne(entry: [String: Any], packRoot: URL,
                                  fileIndex: [String: URL], usedSlugs: inout Set<String>,
                                  store: Store) throws -> Imported {
        var warnings: [String] = []
        let manifestName = stringValue(entry["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSlug = stringValue(entry["slug"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !manifestName.isEmpty || !rawSlug.isEmpty else {
            throw SkipReason(reason: "缺少 name / slug")
        }
        if manifestName.count > maxNameChars {
            throw SkipReason(reason: "技能名过长（\(manifestName.count) 字）")
        }

        // 1) 找正文：优先 manifest 记录的 file，其次 skills/<slug>.md，最后按技能名在包内匹配
        var mdURL: URL?
        let fileCandidates = [stringValue(entry["file"]),
                              safeSlug(rawSlug, fallbackName: manifestName) + ".md"]
        for c in fileCandidates where !c.isEmpty {
            let name = c.hasSuffix(".md") ? c : c + ".md"
            if let url = fileIndex[name] ?? fileIndex[name.lowercased()] {
                mdURL = url
                break
            }
        }
        if mdURL == nil, !manifestName.isEmpty {
            for url in Set(fileIndex.values) {
                guard let text = try? String(contentsOf: url, encoding: .utf8),
                      let parsed = StewardWorkspace.parseSkill(text, fallbackName: url.deletingPathExtension().lastPathComponent),
                      canonicalName(parsed.name) == canonicalName(manifestName) else { continue }
                mdURL = url
                break
            }
        }

        // 2) 解析正文；文件缺的元信息用 manifest 兜底
        var skill = StewardSkill()
        if let url = mdURL {
            if let size = fileSize(url), size > maxSkillFileBytes {
                throw SkipReason(reason: "技能文件过大（\(size / 1024) KB）：\(url.lastPathComponent)")
            }
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  var parsed = StewardWorkspace.parseSkill(text, fallbackName: url.deletingPathExtension().lastPathComponent) else {
                throw SkipReason(reason: "文件 \(url.lastPathComponent) 解析失败")
            }
            if parsed.name.isEmpty { parsed.name = manifestName }
            if parsed.summary.isEmpty { parsed.summary = stringValue(entry["description"]) }
            if parsed.whenToUse.isEmpty { parsed.whenToUse = stringValue(entry["when"]) }
            if parsed.scope.isEmpty { parsed.scope = stringValue(entry["scope"]) }
            if parsed.tools.isEmpty { parsed.tools = stringValue(entry["tools"]) }
            if parsed.template.isEmpty { parsed.template = stringValue(entry["template"]) }
            skill = parsed
        } else {
            let steps = stringValue(entry["steps"])
            guard !steps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SkipReason(reason: "包内缺少技能正文（skills/*.md 或 manifest 的 steps）")
            }
            skill.name = manifestName.isEmpty ? rawSlug : manifestName
            skill.summary = stringValue(entry["description"])
            skill.whenToUse = stringValue(entry["when"])
            skill.scope = stringValue(entry["scope"])
            skill.tools = stringValue(entry["tools"])
            skill.template = stringValue(entry["template"])
            skill.steps = steps
        }
        skill.name = skill.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if skill.name.isEmpty {
            throw SkipReason(reason: "缺少技能名")
        }
        if skill.name.count > maxNameChars {
            throw SkipReason(reason: "技能名过长（\(skill.name.count) 字）")
        }
        if skill.steps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SkipReason(reason: "《\(skill.name)》没有正文步骤")
        }
        if skill.steps.count > maxStepsChars {
            throw SkipReason(reason: "《\(skill.name)》正文过长（\(skill.steps.count) 字，上限 \(maxStepsChars)）")
        }
        if skill.scope.isEmpty { skill.scope = "general" }

        // 3) slug 归一：新技能一律用 name 哈希（与对话沉淀 / 文件解析同一口径），
        //    防止同一技能因为来源不同（老 Agent 的英文 slug vs 名字哈希）在库里存成两份。
        //    包里手写的 slug 只用来匹配已有技能，不再作为新技能的 slug。
        let canonical = safeSlug(StewardDocs.slugify(skill.name), fallbackName: skill.name)
        let raw = rawSlug.isEmpty ? "" : safeSlug(rawSlug, fallbackName: skill.name)

        // 4) 匹配已有技能：rawSlug → 归一 slug → 技能名（同名不同 slug 的存量靠这一步收敛）
        let existing = bestExisting(rawSlug: raw, canonical: canonical, name: skill.name, store: store)
        if let existing, existing.slug != raw, existing.slug != canonical {
            warnings.append("《\(skill.name)》按名称匹配到已有技能（slug \(existing.slug)），已更新而不是新增")
        }
        if existing != nil {
            let sameName = store.stewardSkills.filter { canonicalName($0.name) == canonicalName(skill.name) }
            if sameName.count > 1 {
                warnings.append("本机有 \(sameName.count) 条同名技能《\(skill.name)》，本次只更新了其中一条，可在技能库点「合并同名技能」")
            }
        }

        // 5) tools 白名单过滤：只保留系统认识的只读动作，越权条目丢弃并上报
        let (tools, rejected) = sanitizeTools(skill.tools, skillName: skill.name)
        skill.tools = tools

        // 6) 落库（更新时保留原有 source / uses；enabled 仅在 manifest 明确给出时应用）
        let isNew = existing == nil
        skill.id = existing?.id ?? 0
        if let existing {
            // 包里为空的字段不把库里已有内容清空（"保留已有、补空字段"）
            if skill.summary.isEmpty { skill.summary = existing.summary }
            if skill.whenToUse.isEmpty { skill.whenToUse = existing.whenToUse }
            if skill.steps.isEmpty { skill.steps = existing.steps }
            if skill.template.isEmpty { skill.template = existing.template }
            if skill.tools.isEmpty { skill.tools = existing.tools }
            if skill.scope.isEmpty || skill.scope == "general" { skill.scope = existing.scope }
        }
        if let existing {
            skill.slug = existing.slug
            usedSlugs.insert(existing.slug.lowercased())
        } else {
            skill.slug = uniqueSlug(canonical, used: &usedSlugs)
        }
        skill.source = existing?.source ?? "file"
        // 本机执行授权不能被技能包撤销/授予：导入永远沿用本机已有授权（新技能默认 0）
        skill.allowLocal = existing?.allowLocal ?? 0

        // 7) template 校验：包里绑定的任务模板本机不存在时清空并提示。
        //    不清空的话执行时会静默跳过模板，用户会以为绑定生效了。
        let tpl = skill.template.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tpl.isEmpty, !store.agents.contains(where: { $0.slug == tpl }) {
            skill.template = ""
            warnings.append("《\(skill.name)》绑定的任务模板「\(tpl)」本机不存在，已取消绑定")
        }

        let id = store.saveSkill(skill, overwriteExec: true)
        if let enabled = intValue(entry["enabled"]), id > 0 {
            let on = enabled != 0
            if (store.stewardSkills.first { $0.id == id }?.enabled == 1) != on {
                store.setSkillEnabled(id, on)
            }
        }

        // 8) 同步写入工作区：走 StewardWorkspace.writeSkill，别绕开它自己写文件
        StewardWorkspace.writeSkill(skill)

        return Imported(isNew: isNew, rejectedTools: rejected, warnings: warnings)
    }

    // MARK: - 导入：同名归一 / slug 去撞 / 已有技能挑选

    /// 名称归一（与 StewardSkillDedupe 同一口径）：去首尾空白 + 小写
    private static func canonicalName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 匹配已有技能：先 rawSlug，再归一后的 slug，最后按名称。
    /// 名称命中多条（历史遗留的同名不同 slug）时选最该保留的那条：启用 → 用得多的 → id 小的。
    private static func bestExisting(rawSlug: String, canonical: String, name: String,
                                     store: Store) -> StewardSkill? {
        let pool = store.stewardSkills
        if !rawSlug.isEmpty, let hit = pool.first(where: { $0.slug == rawSlug }) { return hit }
        if let hit = pool.first(where: { $0.slug == canonical }) { return hit }
        let key = canonicalName(name)
        return pool.filter { canonicalName($0.name) == key }
            .sorted(by: keepFirstForMerge)
            .first
    }

    private static func keepFirstForMerge(_ a: StewardSkill, _ b: StewardSkill) -> Bool {
        if a.enabled != b.enabled { return a.enabled > b.enabled }
        if a.uses != b.uses { return a.uses > b.uses }
        return a.id < b.id
    }

    /// 新技能 slug 撞车时加序号（两条不同技能恰好同哈希也别揉成一条）
    private static func uniqueSlug(_ base: String, used: inout Set<String>) -> String {
        var slug = base
        var n = 2
        while used.contains(slug.lowercased()) {
            slug = "\(base)-\(n)"
            n += 1
        }
        used.insert(slug.lowercased())
        return slug
    }

    /// 包内同名条目合并：同一技能被拆成多条时只导一条。
    /// 原则与落库更新一致：保留先出现的非空值，后面的只补空字段。
    private static func mergeEntriesByName(_ entries: [[String: Any]]) -> ([[String: Any]], Int) {
        var order: [String] = []
        var merged: [String: [String: Any]] = [:]
        var folded = 0
        for e in entries {
            var key = entryKey(e)
            if key.isEmpty { key = "row-" + UUID().uuidString }
            if var exist = merged[key] {
                for field in mergeableEntryKeys {
                    let current = stringValue(exist[field]).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard current.isEmpty else { continue }
                    let incoming = stringValue(e[field]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !incoming.isEmpty { exist[field] = e[field] }
                }
                merged[key] = exist
                folded += 1
            } else {
                order.append(key)
                merged[key] = e
            }
        }
        return (order.compactMap { merged[$0] }, folded)
    }

    private static let mergeableEntryKeys = ["name", "description", "when", "scope", "tools",
                                             "template", "steps", "file", "slug"]

    private static func entryKey(_ e: [String: Any]) -> String {
        let name = stringValue(e["name"])
        if !canonicalName(name).isEmpty { return "name:" + canonicalName(name) }
        let slug = stringValue(e["slug"])
        if !canonicalName(slug).isEmpty { return "slug:" + canonicalName(slug) }
        return ""
    }

    private static func fileSize(_ url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    /// tools 字段清洗：逗号分隔 → 去空去重 → 只保留 StewardTools 目录里的只读动作，
    /// 输出顺序按动作目录排（和技能库 UI 保存的顺序一致，存库稳定）。
    private static func sanitizeTools(_ raw: String, skillName: String) -> (String, [String]) {
        let allowed = allowedTools
        // 兼容 `[a, b]` / 换行分隔这类手写 frontmatter
        let normalized = raw
            .replacingOccurrences(of: "[", with: " ")
            .replacingOccurrences(of: "]", with: " ")
            .replacingOccurrences(of: "\n", with: ",")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
        var kept = Set<String>()
        var rejected: [String] = []
        for item in normalized.split(separator: ",") {
            let t = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            // hermes / Claude-Code 的技能包常写 Bash / Read / WebFetch，先归一成我们的 kind 再判断
            let kind = StewardTools.canonicalKind(t)
            if allowed.contains(kind) {
                kept.insert(kind)
            } else {
                rejected.append("\(t)（\(skillName)）")
            }
        }
        let ordered = (StewardTools.skillKinds + StewardTools.localKinds).filter { kept.contains($0) }
        return (ordered.joined(separator: ","), rejected)
    }

    // MARK: - manifest 内容

    private static func manifestEntry(_ s: StewardSkill, file: String) -> [String: Any] {
        [
            "slug": s.slug,
            "name": s.name,
            "description": s.summary,
            "when": s.whenToUse,
            "scope": s.scope.isEmpty ? "general" : s.scope,
            "tools": s.tools,
            "template": s.template,
            "enabled": s.enabled,
            "uses": s.uses,
            // 正文文件名（兼容 slug 被清洗后与文件名不一致的极端情况）
            "file": file,
        ]
    }

    private static func readme(count: Int) -> String {
        """
        # RDWorkbench 技能包

        - 导出时间：\(DateUtil.now())
        - 技能数量：\(count) 个
        - manifest 格式版本：\(formatVersion)
        - 应用：\(appName)

        ## 这是什么

        一组「程序性技能」：每个技能是一段 Markdown 文件，frontmatter 写元信息
        （name / description / when / scope / tools / template），正文是分步做法。
        人和模型都能读，也都能改。

        ## 怎么导入

        1. 打开「研发管理工作台 → AI 智能体 → 技能库」；
        2. 点「导入技能包…」，选择这个 zip；
        3. 完成后会显示新增 / 更新的条数，以及被丢弃的越权动作。

        也可以手动导入：把 `skills/` 里的 `.md` 文件直接拷进 `~/.rdworkbench_lw/skills/`，
        然后在技能库点「从文件重新载入」（或重启应用）即可生效。

        ## 安全说明

        - 技能执行时只能调用只读动作（收邮件 / 读邮件 / 服务器巡检 / 页面导航 / 跑任务模板），
          `tools` 里写了系统不认识或写入类的动作，导入时会被直接丢弃并在结果里列出。
        - 包里只有技能文本与元数据，不含账号、密钥、邮件、任务等任何工作台业务数据。

        ## 包内结构

        ```
        manifest.json      技能元数据与格式版本
        skills/<slug>.md   技能正文（与工作区文件格式完全一致）
        README.md          本说明
        ```
        """
    }

    // MARK: - 打包 / 解包（ditto，对中文文件名最稳，与备份一致）

    private static func zip(contentsOf src: URL, to dest: URL) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: dest.path, isDirectory: &isDir) {
            if isDir.boolValue { throw SkillPackError.destinationIsDirectory(dest.path) }
            try fm.removeItem(at: dest)
        }
        // CLI 传入的父目录可能还不存在
        let parent = dest.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        guard runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", src.path, dest.path]) else {
            try? fm.removeItem(at: dest)
            throw SkillPackError.zipFailed("ditto 打包命令执行失败")
        }
        guard fm.fileExists(atPath: dest.path) else {
            throw SkillPackError.zipFailed("打包后没有生成 \(dest.lastPathComponent)")
        }
        let attrs = try? fm.attributesOfItem(atPath: dest.path)
        let size = (attrs?[.size] as? Int64) ?? 0
        if size == 0 {
            try? fm.removeItem(at: dest)
            throw SkillPackError.zipFailed("打包产物为空")
        }
    }

    private static func unzip(_ src: URL, to dest: URL) throws {
        guard FileManager.default.fileExists(atPath: src.path) else {
            throw SkillPackError.unzipFailed("文件不存在：\(src.path)")
        }
        guard runTool("/usr/bin/ditto", ["-x", "-k", src.path, dest.path]) else {
            throw SkillPackError.unzipFailed("ditto 解包命令执行失败")
        }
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

    /// 跑系统命令并取回 stdout（只用于读 zip 条目清单这类纯读操作）。
    /// 先读完管道再 wait，避免输出量大时子进程被管道写满卡死。
    private static func runToolOutput(_ path: String, _ args: [String]) -> String? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - 路径与安全校验

    /// 只保留字母 / 数字 / - _ .，防止 manifest 里的 slug 带 `../` 写出工作区
    private static func safeSlug(_ raw: String, fallbackName: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = StewardDocs.slugify(fallbackName) }
        let allowedChars = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        var cleaned = ""
        for ch in s {
            cleaned.append(allowedChars.contains(ch) ? ch : "-")
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        if cleaned.isEmpty || cleaned.contains("..") || cleaned.count > 80 {
            cleaned = StewardDocs.slugify(fallbackName)
        }
        return cleaned
    }

    /// manifest.json 可能在 zip 根目录，也可能被 Finder 多包了一层目录
    private static func manifestDirectory(in outDir: URL) throws -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: outDir.appendingPathComponent("manifest.json").path) { return outDir }
        if let children = try? fm.contentsOfDirectory(at: outDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for c in children {
                let isDir = (try? c.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir, fm.fileExists(atPath: c.appendingPathComponent("manifest.json").path) { return c }
            }
        }
        throw SkillPackError.manifestMissing
    }

    /// 包内文件索引：键同时保留「带 .md」和「不带 .md」两种写法
    private static func markdownIndex(in dir: URL) -> [String: URL] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return [:]
        }
        var idx: [String: URL] = [:]
        for f in files where f.pathExtension.lowercased() == "md" {
            idx[f.lastPathComponent] = f
            idx[f.lastPathComponent.lowercased()] = f
            let base = (f.lastPathComponent as NSString).deletingPathExtension
            idx[base] = f
            idx[base.lowercased()] = f
        }
        return idx
    }

    /// 解包前先读 zip 条目清单：拒绝绝对路径 / `..` / Windows 分隔符 / 超量条目。
    /// ditto 解包时未必会拦 `../`，所以在解包前看清单；系统 unzip 不可用时退化为解包后的 ensureSafeLayout。
    private static func preflightZip(_ url: URL) throws {
        guard let listing = runToolOutput("/usr/bin/unzip", ["-Z1", url.path]) else { return }
        var count = 0
        for line in listing.split(separator: "\n", omittingEmptySubsequences: true) {
            let entry = line.trimmingCharacters(in: .whitespaces)
            guard !entry.isEmpty else { continue }
            count += 1
            if entry.hasPrefix("/") || entry.contains("\\")
                || entry.split(separator: "/").contains("..") {
                throw SkillPackError.manifestInvalid("包内文件路径越界：\(entry)")
            }
        }
        if count > maxEntries {
            throw SkillPackError.unzipFailed("包内条目过多（\(count) 个，上限 \(maxEntries)）")
        }
    }

    /// 解包后校验：所有文件都在临时目录内，且只允许普通文件 / 目录（拒绝符号链接、设备文件等）。
    private static func ensureSafeLayout(_ root: URL) throws {
        let fm = FileManager.default
        let rootPath = root.standardizedFileURL.path
        guard let en = fm.enumerator(at: root,
                                     includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey,
                                                                  .isDirectoryKey, .fileSizeKey]) else { return }
        var total: Int64 = 0
        for case let url as URL in en {
            let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey,
                                                         .isDirectoryKey, .fileSizeKey])
            if vals?.isSymbolicLink == true {
                throw SkillPackError.manifestInvalid("包内不允许符号链接：\(url.lastPathComponent)")
            }
            let direct = url.standardizedFileURL.path
            guard direct == rootPath || direct.hasPrefix(rootPath + "/") else {
                throw SkillPackError.manifestInvalid("包内文件路径越界：\(url.lastPathComponent)")
            }
            guard vals?.isDirectory == true || vals?.isRegularFile == true else {
                throw SkillPackError.manifestInvalid("包内有非普通文件：\(url.lastPathComponent)")
            }
            if vals?.isRegularFile == true {
                total += Int64(vals?.fileSize ?? 0)
                if total > Int64(maxUnpackedBytes) {
                    throw SkillPackError.unzipFailed("解包后体积过大（上限 \(maxUnpackedBytes / 1024 / 1024) MB）")
                }
            }
        }
    }

    // MARK: - 小工具

    /// 导出前的同名去重：同一技能（名称 trim+小写）只导一条，优先启用 / 用得多的 / id 小的
    private static func dedupe(_ skills: [StewardSkill]) -> [StewardSkill] {
        let sorted = skills.sorted { a, b in
            if a.enabled != b.enabled { return a.enabled > b.enabled }
            if a.uses != b.uses { return a.uses > b.uses }
            return a.id < b.id
        }
        var seen = Set<String>()
        var out: [StewardSkill] = []
        for s in sorted {
            let nameKey = canonicalName(s.name)
            let key = nameKey.isEmpty
                ? (s.slug.isEmpty ? StewardDocs.slugify(s.name) : s.slug).lowercased()
                : nameKey
            if seen.insert(key).inserted { out.append(s) }
        }
        return out
    }

    private static func stringValue(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let b = any as? Bool { return b ? 1 : 0 }
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
}
