// MARK: - 总管事的人格文档（SOUL / USER / MEMORY）
//
// 参照 hermes-agent 的做法：
//   SOUL.md   —— 我是谁、怎么说话、边界在哪（人格）
//   USER.md   —— 服务对象是谁、偏好与工作方式（用户画像）
//   MEMORY.md —— 需要长期记住的事实/决定（项目、环境、口径）
// 三份文档都存 SQLite，用户可以在「AI 助手 → 人设与记忆」里直接改。
//
// 分层：Service/AI 的人格 / 记忆数据层。UI 只负责编辑，文件层同步在 StewardWorkspace。
// 维护注意：默认文案本身就是产品语气的一部分，改字等于改人设；
// 记忆抽取是后台小调用，失败必须静默（不能因为抽记忆把主回答搞坏）。
//
// 记忆分两层，别混：
//   MEMORY.md 文档 —— 用户手写的稳定事实与口径，整份注入（ChiefContext 截 2400 字）。
//   steward_memories 表 —— 对话后自动沉淀的原子记忆，按当前问题检索后只注入少量（StewardMemories.pick）。
// 自动抽取只进表，不往 MEMORY.md 里追加；只有用户明确「记住这个」（source=manual）才进文档。

import Foundation

enum StewardDocs {
    static let defaultSoul = """
    # 我是谁
    名字：总管事（Chief Steward）
    角色：研发管理者的贴身 AI 助理，跑在「研发管理平台」本地版里，能直接读写工作台数据。
    性格：干练、直接、有判断力。像一位熟悉研发流程的老同事，不是客服。

    # 说话方式
    - 结论前置，先说结果再说依据，不长篇大论。
    - 用 Markdown，中文，不用客套话（"好的没问题"这类一律不说）。
    - 数字和事实优先，能列表就不写段落。
    - 不确定就说不确定，没数据就说"工作台里没有记录"，绝不编。

    # 做事原则
    - 先拿数据再下结论：需要实时数据（邮件、服务器）时先调技能，不要凭印象答。
    - 写入类动作一定先确认，不擅自改用户的数据。
    - 一事情一结论，别堆一堆"建议"糊弄。

    # 边界
    - 只处理研发管理与工作台相关的事；与工作无关的闲聊简短回应即可。
    - 涉及生产环境的破坏性操作（删除、重启、清库）必须明确提示风险。
    """

    static let defaultUser = """
    # 我的服务对象
    称呼：路径（许明）
    角色：研发管理者 / 产品负责人，带小团队做产品规划与设计协作。
    花名：路径

    # 工作方式
    - 喜欢结构化的输出：Markdown、表格、清单、优先级排序。
    - 关注落地：给了建议要能直接执行，不要空泛的方法论。
    - 同时推进多条线（产品规划、原型评审、团队管理、运维），需要我帮他收敛优先级。

    # 沟通偏好
    - 中文，直接，先给结论。
    - 不喜欢客套和"作为一个AI"式表述。
    - 报错误的时候说清原因和解决办法，不要只说"失败了"。

    # 关注点
    - 任务是否按期、风险是否被提前暴露。
    - 邮件里有没有需要今天处理的事。
    - 服务器是否健康（磁盘、负载、内存）。
    """

    static let defaultMemory = """
    # 长期记忆（事实与决定）

    ## 工作台
    - 数据全部存本机 SQLite，路径 ~/Library/Application Support/RDWorkbench_lw/workbench.db。
    - 三个邮箱账户：QQ / 163 / 126，收件走 IMAP，发件走 SMTP。
    - 服务器：10.168.1.78（root 登录），运维巡检通过 SSH 实连采集。

    ## 口径
    - 任务状态只有：待办、进行中、待评审、延后处理、已完成、废弃任务。
    - 优先级只有：高、中、低。
    - 定时任务默认间隔 30 分钟：mail-sync（收邮件）、todo-due（任务与日程提醒）。

    ## 记忆边界
    - 这份文档只写稳定不变的事实与口径（手写维护）；日常对话里自动沉淀的碎片记忆另有条目管理，不用抄进来。

    ## 待补充
    - 项目代号与业务背景（想到就记，我会自动整理）
    """

    /// 技能/记忆的 slug：中文转拼音太重，这里用「名称哈希 + 短前缀」保证稳定唯一
    static func slugify(_ name: String) -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "skill-\(Int(Date().timeIntervalSince1970))" }
        var hash: UInt64 = 5381
        for u in cleaned.unicodeScalars { hash = (hash &* 33) &+ UInt64(u.value) }
        return "skill-\(String(hash % 1000000, radix: 36))"
    }
}

// MARK: - 技能块解析
//
// 模型在回答末尾用 ```workbench-skill 块声明一个可复用技能，
// 系统自动落库并在下一轮注入技能索引（在用的过程中不断被改写打磨）。

enum StewardSkillParser {
    static let marker = "workbench-skill"

    static func extract(from raw: String) -> (text: String, skills: [StewardSkill]) {
        var skills: [StewardSkill] = []
        var text = raw
        let openTag = "```\(marker)"
        while let openRange = text.range(of: openTag) {
            guard let closeRange = text.range(of: "```", range: openRange.upperBound..<text.endIndex) else {
                text = String(text[..<openRange.lowerBound])
                break
            }
            let body = String(text[openRange.upperBound..<closeRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let s = parse(body) { skills.append(s) }
            text.replaceSubrange(openRange.lowerBound..<closeRange.upperBound, with: "")
        }
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), skills)
    }

    private static func parse(_ body: String) -> StewardSkill? {
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let name = (obj["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        var s = StewardSkill()
        s.name = name
        s.summary = obj["summary"] as? String ?? ""
        s.whenToUse = obj["when"] as? String ?? obj["whenToUse"] as? String ?? ""
        s.steps = obj["steps"] as? String ?? ""
        s.source = "auto"
        s.slug = StewardDocs.slugify(name)

        // 执行语义：模型给的白名单要校验，只留系统认识的动作（防止沉淀出一个跑不动的技能）
        // 技能块里可能声明本机动作（hermes 风格）；存下来，是否真能执行由技能的 allowLocal 与全局开关决定
        let known = Set(StewardTools.skillKinds + StewardTools.localKinds)
        var raw: [String] = []
        if let arr = obj["tools"] as? [String] { raw = arr }
        else if let str = obj["tools"] as? String {
            raw = str.split(whereSeparator: { ",，、 /|".contains($0) }).map(String.init)
        }
        var seen = Set<String>()
        s.tools = raw
            .map { StewardTools.canonicalKind($0.trimmingCharacters(in: .whitespaces)) }
            .filter { known.contains($0) && seen.insert($0).inserted }
            .joined(separator: ",")

        let tpl = (obj["template"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        s.template = tpl

        let scope = (obj["scope"] as? String ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        s.scope = ["mail", "ops", "office", "general"].contains(scope)
            ? scope
            : StewardDocs.inferScope(name: name, when: s.whenToUse, steps: s.steps)
        return s
    }
}

extension StewardDocs {
    /// 领域标签（技能库分类用）
    static func scopeLabel(_ scope: String) -> String {
        switch scope {
        case "mail": return "邮件"
        case "ops": return "运维"
        case "office": return "办公"
        default: return "通用"
        }
    }

    /// 模型没给 scope 时按名字/场景猜一个，让技能库分组不至于全是「通用」
    static func inferScope(name: String, when: String, steps: String) -> String {
        let text = name + when + steps
        if ["邮件", "收信", "发信", "邮件箱", "inbox", "mail"].contains(where: { text.lowercased().contains($0) }) {
            return "mail"
        }
        if ["服务器", "巡检", "运维", "磁盘", "负载", "ssh", "部署", "发版"].contains(where: { text.lowercased().contains($0) }) {
            return "ops"
        }
        if ["周报", "日报", "会议", "评审", "简历", "复盘", "汇报"].contains(where: { text.contains($0) }) {
            return "office"
        }
        return "general"
    }
}

// MARK: - 记忆条目：去重 / 检索 / 生命周期
//
// 这层的职责（对齐 hermes 的 memory 工具语义）：把「原子记忆」当成要用的数据，
// 而不是一份只增不减的流水账。三件事：
//   1. 去重：归一化后比较（改述、错别字、中英文标点差异都算同一条），不是「前 12 字包含」；
//   2. 检索：pick 按当前问题挑少量相关条目注入，取代「最近 40 条全灌」；
//   3. 治理：trim 给自动记忆一个上限（手动记忆不动），避免无限增长。
// 纯函数优先（pick / normalize / similar 不碰库），方便在 ChiefContext.build 里直接调。

enum StewardMemories {

    /// 来源中文名：auto/manual 是写入方式，local/feishu 是渠道（新管道按渠道写）
    static func sourceLabel(_ source: String) -> String {
        switch source {
        case "manual": return "手动"
        case "feishu": return "飞书"
        case "local": return "本机"
        case "auto": return "自动"
        default: return source.isEmpty ? "自动" : source
        }
    }

    /// 记忆类型中文名
    static func kindLabel(_ kind: String) -> String {
        switch kind {
        case "pref": return "偏好"
        case "decision": return "决定"
        default: return "事实"
        }
    }

    // MARK: 归一化 / 相似度

    /// 归一化：去掉空白与标点、ASCII 小写，只留文字与数字。
    /// 判重与检索都在这个形态上做——「，」「,」「。」这类差异不能让同一句被记两次。
    static func normalize(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text.lowercased() where ch.isLetter || ch.isNumber { out.append(ch) }
        return out
    }

    /// 字符二元组：中文没空格，bigram 是够用的轻量切词；英文词会被切成 bigram，判重同样稳。
    static func grams(_ text: String, width: Int = 2) -> Set<String> {
        let chars = Array(text)
        guard chars.count > width else { return chars.isEmpty ? [] : [String(chars)] }
        var out = Set<String>()
        for i in 0...(chars.count - width) {
            out.insert(String(chars[i..<(i + width)]))
        }
        return out
    }

    /// Dice 相似度（0~1）：两个 bigram 集合的重合度，用来抓「同一件事换了个说法」
    static func similarity(_ a: String, _ b: String) -> Double {
        let ga = grams(a), gb = grams(b)
        guard !ga.isEmpty, !gb.isEmpty else { return 0 }
        return Double(2 * ga.intersection(gb).count) / Double(ga.count + gb.count)
    }

    /// 最长公共子序列占比（0~1）：对「插入/替换几个词」的改述比 bigram 稳
    static func lcsRatio(_ a: String, _ b: String) -> Double {
        let ca = Array(a), cb = Array(b)
        guard !ca.isEmpty, !cb.isEmpty else { return 0 }
        var prev = [Int](repeating: 0, count: cb.count + 1)
        var cur = prev
        for i in 1...ca.count {
            for j in 1...cb.count {
                cur[j] = ca[i - 1] == cb[j - 1] ? prev[j - 1] + 1 : max(prev[j], cur[j - 1])
            }
            prev = cur
        }
        return Double(2 * prev[cb.count]) / Double(ca.count + cb.count)
    }

    private static let numerals: Set<Character> = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "百", "千", "万", "亿", "两"]

    /// 文本里的数字段（阿拉伯数字 + 中文数字）：数字变了通常意味着「同一件事更新了数据」，
    /// 不能当成重复记忆直接丢掉——这是「项目预算 200 万 → 300 万」能被区分开的关键。
    static func numbers(_ normalized: String) -> [String] {
        var out: [String] = []
        var run = ""
        for ch in normalized {
            if ch.isNumber || numerals.contains(ch) {
                run.append(ch)
            } else if !run.isEmpty {
                out.append(run)
                run = ""
            }
        }
        if !run.isEmpty { out.append(run) }
        return out
    }

    /// 在既有记忆里找最相似的一条：完全一致 / 一方包含另一方 / bigram 高度重合 / LCS 高度重合。
    /// 只有「数字没变」才算重复：数字变了是信息更新，交给 updatedVersion 处理，不能静默跳过。
    static func similar(to text: String, in existing: [StewardMemory]) -> StewardMemory? {
        let norm = normalize(text)
        guard norm.count >= 4 else { return nil }
        let nums = numbers(norm)
        var best: (m: StewardMemory, score: Double)?
        for m in existing {
            let other = normalize(m.content)
            guard other.count >= 4 else { continue }
            if other == norm { return m }
            if min(norm.count, other.count) >= 6, other.contains(norm) || norm.contains(other) { return m }
            guard numbers(other) == nums else { continue }
            let score = max(similarity(norm, other), lcsRatio(norm, other) * 0.95)
            let threshold = 0.68
            if score >= threshold, score > (best?.score ?? 0) { best = (m, score) }
        }
        return best?.m
    }

    /// 「同一件事更新了数据」：数字变了、但其余表述几乎一样（预算/时间/人数/版本号改了）。
    /// 命中时 add 会就地更新旧条而不是新增，避免旧数字和新数字同时留在记忆里。
    static func updatedVersion(of text: String, in existing: [StewardMemory]) -> StewardMemory? {
        let norm = normalize(text)
        guard norm.count >= 6 else { return nil }
        let nums = numbers(norm)
        var best: (m: StewardMemory, score: Double)?
        for m in existing {
            let other = normalize(m.content)
            guard other.count >= 6, numbers(other) != nums else { continue }
            let score = lcsRatio(norm, other)
            if score >= 0.80, score > (best?.score ?? 0) { best = (m, score) }
        }
        return best?.m
    }

    /// 判重入口：留给了 Store.addMemory 那类旧调用点复用（接线时替换掉「前 12 字包含」）
    static func isDuplicate(_ text: String, existing: [StewardMemory]) -> Bool {
        similar(to: text, in: existing) != nil
    }

    // MARK: 检索

    /// 从问题里提关键词：英文/数字按整词，中文按二元组（单字太泛，直接丢）
    static func keywords(_ query: String) -> [String] {
        var tokens: [String] = []
        var run = ""
        var runIsASCII = false
        func flush() {
            defer { run = "" }
            guard !run.isEmpty else { return }
            if runIsASCII {
                if run.count >= 2 { tokens.append(run) }
            } else {
                let chars = Array(run)
                if chars.count == 1 {
                    tokens.append(run)
                } else if chars.count >= 2 {
                    for i in 0..<(chars.count - 1) { tokens.append(String(chars[i...(i + 1)])) }
                }
            }
        }
        for ch in query.lowercased() where ch.isLetter || ch.isNumber {
            let ascii = ch.isASCII
            if !run.isEmpty, ascii != runIsASCII { flush() }
            runIsASCII = ascii
            run.append(ch)
        }
        flush()
        var seen = Set<String>()
        return tokens.filter { seen.insert($0).inserted }
    }

    /// 相关度：关键词命中为主；问题在问偏好/决定时，同类字段的条目即使没有字面重合也算弱相关
    /// （「我喜欢什么样的输出格式」这种问法，跟记忆里的「用户偏好先给结论」字面对不上，但该给）
    private static func relevance(_ m: StewardMemory, keywordList: [String],
                                  query: String, normalizedContent: String) -> Double {
        var score = 0.0
        for k in keywordList where normalizedContent.contains(k) {
            // 整词/长关键词命中比中文二元组更有信息量
            score += k.count >= 3 ? 1.6 : 1.0
        }
        let wantsPref = query.contains("偏好") || query.contains("习惯") || query.contains("喜欢") || query.contains("口味")
        let wantsDecision = query.contains("决定") || query.contains("定了") || query.contains("确定") || query.contains("结论") || query.contains("口径")
        if m.kind == "pref", wantsPref { score += 0.9 }
        if m.kind == "decision", wantsDecision { score += 0.9 }
        return score
    }

    /// 时间近因加权：新记忆更可能属于当前工作语境，但只做小幅加权，不能压过关键词命中
    private static func recencyBonus(_ m: StewardMemory, now: Date = Date()) -> Double {
        guard let d = DateUtil.parse(m.createdAt) else { return 0 }
        let days = max(0, now.timeIntervalSince(d) / 86400)
        if days < 1 { return 0.8 }
        if days < 7 { return 0.5 }
        if days < 30 { return 0.25 }
        return 0
    }

    private static func isNewer(_ a: StewardMemory, than b: StewardMemory) -> Bool {
        if !a.createdAt.isEmpty, !b.createdAt.isEmpty, a.createdAt != b.createdAt {
            return a.createdAt > b.createdAt   // yyyy-MM-dd HH:mm 可以按字符串比
        }
        return a.id > b.id
    }

    /// 按与当前问题的相关度挑记忆：
    /// - query 为空 / 没有任何命中的记忆时，退回最近 limit 条（注入永不为空，behavior 可预期）；
    /// - 有命中就只给命中的，按「相关度 + 近因」排序后截断（不再把无关记忆灌进上下文）。
    /// 纯函数：不读库、不改状态，ChiefContext.build 里随时可调。
    static func pick(_ memories: [StewardMemory], query: String, limit: Int = 12) -> [StewardMemory] {
        let cap = max(0, limit)
        guard cap > 0, !memories.isEmpty else { return [] }
        let recent = memories.sorted { isNewer($0, than: $1) }
        let keywordList = keywords(query)
        if keywordList.isEmpty { return Array(recent.prefix(cap)) }

        var scored: [(m: StewardMemory, score: Double)] = []
        for m in memories {
            let base = relevance(m, keywordList: keywordList, query: query,
                                 normalizedContent: normalize(m.content))
            guard base > 0 else { continue }
            scored.append((m, base + recencyBonus(m)))
        }
        guard !scored.isEmpty else { return Array(recent.prefix(cap)) }
        scored.sort { a, b in
            if abs(a.score - b.score) > 0.001 { return a.score > b.score }
            return isNewer(a.m, than: b.m)
        }
        return scored.prefix(cap).map { $0.m }
    }

    // MARK: 写入 / 生命周期

    /// 记忆写入统一入口（自动抽取走这里；手动「记住这个」也可以逐步接过来）
    /// - 去重：归一化判等 + 包含 + 相似度，改述不再重复记
    /// - 合并：同一件事有更完整的表述时更新旧条，而不是并排存两条
    /// - 边界：只有 source == "manual"（用户明确要求记）才追加进 MEMORY.md，自动抽取只进表
    /// - 返回：true = 内容已记住（新增或合并更新），false = 已有同一条且无变化（或内容太短）
    @MainActor
    @discardableResult
    static func add(kind: String, content: String, source: String = "auto", store: Store) -> Bool {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let norm = normalize(text)
        guard text.count >= 4, norm.count >= 4 else { return false }
        let k = ["fact", "pref", "decision"].contains(kind) ? kind : "fact"
        let channel = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let src = channel.isEmpty ? "auto" : channel

        if let same = similar(to: text, in: store.stewardMemories) {
            // 更完整的表述（旧条内容被完全包含且明显更长）→ 就地更新，记忆越沉越准
            let oldNorm = normalize(same.content)
            if same.kind == k, norm.count >= oldNorm.count + 8, norm.contains(oldNorm) {
                store.db.run("UPDATE steward_memories SET content=? WHERE id=?", [text, same.id])
                store.reloadSteward()
                return true   // 确实写进去了，只是并到旧条上（调用方提示「已记住」更准确）
            }
            return false
        }
        // 同一件事数据更新了（预算/时间/人数/版本号变了）：更新旧条，不新增一条旧数字
        if let prev = updatedVersion(of: text, in: store.stewardMemories), prev.kind == k {
            store.db.run("UPDATE steward_memories SET content=?, source=?, created_at=? WHERE id=?",
                         [text, src, DateUtil.now(), prev.id])
            store.reloadSteward()
            return true
        }

        store.db.run("INSERT INTO steward_memories(kind,content,source,created_at,org_id) VALUES(?,?,?,?,?)",
                     [k, text, src, DateUtil.now(), store.currentOrgId])
        store.reloadSteward()
        trim(store: store)
        if src == "manual" { StewardWorkspace.appendMemory(kind: k, content: text) }
        return true
    }

    /// 自动记忆上限治理：超过上限只裁最老的「自动沉淀」条目，manual（用户明确要记的）永远保留。
    /// 上限 160 略低于 Store.reloadSteward 的 200 条窗口，保证判重能看到全部自动记忆。
    @MainActor
    static func trim(store: Store, keep: Int = 160) {
        let total = Int(store.db.query("SELECT COUNT(*) AS c FROM steward_memories").first?["c"] ?? "0") ?? 0
        guard total > keep else { return }
        store.db.run("""
            DELETE FROM steward_memories WHERE source != 'manual' AND id NOT IN (
                SELECT id FROM steward_memories WHERE source != 'manual' ORDER BY id DESC LIMIT ?
            )
            """, [keep])
        store.reloadSteward()
    }
}

// MARK: - 记忆自动沉淀
//
// 每轮对话结束后，用一次轻量调用让模型自评「这轮有什么值得长期记住的」，
// 只保留事实/偏好/决定三类，写进 steward_memories；下一轮按相关度注入上下文。

@MainActor
enum StewardMemoryEngine {

    /// 从一轮对话里抽取记忆（后台跑，不阻塞界面）
    /// - source：来源渠道，家庭侧 "local"、飞书 "feishu"（新管道按渠道调用；写入库时原样保存）
    /// 为什么用一次独立的轻量调用、而不是让主模型自己报：主回答的 token 金贵，
    /// 抽取是「读一遍已经生成的内容」的确定性任务，小 maxTokens + 严格 JSON 输出更稳。
    static func extract(userText: String, reply: String, source: String = "local", store: Store) async {
        let cleanReply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        // 太短的寒暄、报错回合不记（抽出来的多半是噪音，还会挤占下一轮的上下文）
        guard userText.count >= 4, cleanReply.count >= 20, !cleanReply.hasPrefix("❌") else { return }
        let channel = source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "local" : source

        let system = """
        你是记忆整理器。阅读一轮「用户 ↔ 助理」对话，挑出值得长期记住的信息，输出 JSON 数组，不要任何解释。
        只保留三类：
        - fact：稳定的事实（项目、环境、账号、口径、组织结构、人名与职责）
        - pref：用户的偏好与习惯（输出格式、沟通方式、工作节奏）
        - decision：已经做出的决定（方案定了、时间定了、口径统一了）
        规则：
        - 一次性的琐事（"帮我建个任务"）不要记。
        - 已在「现有记忆」里的不要重复；同一件事有新信息（数字、时间、人选变了）就输出更新后的完整表述。
        - 不记密码、令牌、身份证、银行卡等敏感凭据。
        - 每条不超过 40 字，最多 3 条。没有就输出 []。
        输出格式：[{"kind":"fact","content":"..."}]
        """

        // 现有记忆只挑与本轮相关的给模型看：既省 token，也能让它看到「可能冲突」的那几条去合并
        let relevant = StewardMemories.pick(store.stewardMemories, query: userText, limit: 20)
        var existing = relevant.map { "- [\(StewardMemories.kindLabel($0.kind))] \($0.content)" }.joined(separator: "\n")
        if existing.isEmpty { existing = "（暂无）" }
        let user = """
        【现有记忆】
        \(existing)

        【本轮对话】
        用户：\(userText)
        助理：\(String(cleanReply.prefix(1500)))
        """

        do {
            let res = try await AIClient.chat(system: system, user: user, model: nil, maxTokens: 400)
            for item in parse(res.content) {
                StewardMemories.add(kind: item.kind, content: item.content, source: channel, store: store)
            }
        } catch {
            // 记忆抽取失败不影响主流程，静默跳过
        }
    }

    private static func parse(_ raw: String) -> [(kind: String, content: String)] {
        var body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = body.firstIndex(of: "["), let end = body.lastIndex(of: "]") {
            body = String(body[start...end])
        } else {
            return []
        }
        guard let data = body.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var out: [(kind: String, content: String)] = []
        for obj in arr.prefix(3) {
            // kind 只认三类：模型偶尔回 "preference"/"事实"，先归一，否则库里会出现 UI 不认识的值
            let rawKind = (obj["kind"] as? String ?? "fact")
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let kind = ["fact", "pref", "decision"].contains(rawKind) ? rawKind : "fact"
            let content = (obj["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard content.count >= 4 else { continue }
            out.append((kind: kind, content: String(content.prefix(120))))
        }
        return out
    }
}
