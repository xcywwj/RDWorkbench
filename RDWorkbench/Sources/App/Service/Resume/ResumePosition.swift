import Foundation

// 简历的岗位方向识别：从文件名与简历正文里读「这份简历应聘什么岗位」。
//
// 为什么单独一个文件：批量导入要先在后台把 N 份简历跑一遍（PDF 文字层 / OCR / Word 解析都可能慢），
// 识别逻辑必须是纯函数、不碰 UI 与数据库，才能放进 detached task 且能被单测覆盖。
//
// 两套词表是有意分开的：
//   roleKeywords —— 「我是做什么的」：前端 / 后端 / 运维 / 测试 / 算法…，正文整篇扫描只认这一套；
//   techKeywords —— 技术栈：Java / Vue / Python…，只在文件名与「求职意向」这类明确语境里参与判断。
// 合成一套会让「后端简历技能栏里写了 Vue」被判成前端，所以正文兜底扫描绝不看技术栈词。
//
// 权重不是出现次数：算法工程师（Python）应当是算法而不是后端，故角色词权重普遍高于技术栈词。

struct ResumePositionGuess {
    var direction: String = ResumePosition.other
    var title: String = ""          // 命中的原始岗位名称（如「后端开发工程师」「Java开发」）
    var source: String = "未识别"    // 文件名 / 简历内容 / 未识别
}

enum ResumePosition {
    static let other = "其他"

    /// 筛选菜单与批量导入岗位下拉的唯一来源（顺序即展示顺序）
    static let directions = ["前端", "后端", "全栈", "移动端", "运维", "测试", "算法", "数据", "产品", "设计", "项目管理", "安全", other]

    // MARK: 词表

    private static let roleKeywords: [(keyword: String, direction: String, weight: Int)] = [
        // 前端
        ("web前端", "前端", 12), ("前端开发工程师", "前端", 14), ("前端开发", "前端", 12),
        ("前端工程师", "前端", 12), ("前端", "前端", 10), ("h5开发", "前端", 9), ("小程序开发", "前端", 8),
        // 后端
        ("后端开发工程师", "后端", 14), ("后端开发", "后端", 12), ("后端工程师", "后端", 12),
        ("服务端开发", "后端", 12), ("服务端", "后端", 10), ("后端", "后端", 10),
        ("java开发工程师", "后端", 14), ("java开发", "后端", 12),
        ("架构师", "后端", 12), ("技术负责人", "后端", 9),
        // 全栈
        ("全栈开发", "全栈", 14), ("全栈工程师", "全栈", 14), ("全栈", "全栈", 12),
        // 移动端
        ("ios开发", "移动端", 12), ("ios工程师", "移动端", 12), ("ios", "移动端", 10),
        ("android开发", "移动端", 12), ("android工程师", "移动端", 12), ("android", "移动端", 10),
        ("安卓开发", "移动端", 12), ("安卓", "移动端", 10), ("鸿蒙", "移动端", 10),
        ("flutter开发", "移动端", 10), ("flutter", "移动端", 8),
        ("移动端开发", "移动端", 12), ("移动端", "移动端", 10),
        // 运维
        ("运维开发工程师", "运维", 14), ("运维开发", "运维", 13), ("运维工程师", "运维", 13),
        ("系统运维", "运维", 12), ("运维", "运维", 11), ("sre", "运维", 11), ("devops", "运维", 11),
        ("云计算工程师", "运维", 12), ("云计算", "运维", 9), ("云原生", "运维", 8),
        ("网络运维", "运维", 11), ("网络工程师", "运维", 10),
        // 测试
        ("测试开发工程师", "测试", 14), ("测试开发", "测试", 13), ("自动化测试", "测试", 13),
        ("性能测试", "测试", 12), ("软件测试", "测试", 12), ("测试工程师", "测试", 13),
        ("测试", "测试", 10), ("qa工程师", "测试", 12),
        // 算法
        ("算法工程师", "算法", 14), ("算法", "算法", 11), ("机器学习工程师", "算法", 14),
        ("机器学习", "算法", 12), ("深度学习", "算法", 12), ("自然语言处理", "算法", 13),
        ("nlp", "算法", 10), ("计算机视觉", "算法", 13), ("推荐算法", "算法", 13), ("大模型", "算法", 10),
        // 数据
        ("数据分析师", "数据", 14), ("数据分析", "数据", 13), ("数据开发工程师", "数据", 14),
        ("数据开发", "数据", 13), ("大数据开发", "数据", 13), ("大数据", "数据", 12),
        ("数据仓库", "数据", 12), ("数据挖掘", "数据", 12), ("bi工程师", "数据", 10), ("dba", "数据", 10),
        // 产品
        ("产品经理", "产品", 14), ("产品助理", "产品", 10), ("产品总监", "产品", 12), ("产品", "产品", 8),
        // 设计
        ("ui设计师", "设计", 14), ("ux设计师", "设计", 14), ("视觉设计师", "设计", 14), ("交互设计师", "设计", 14),
        ("ui设计", "设计", 13), ("ux设计", "设计", 13), ("视觉设计", "设计", 13), ("交互设计", "设计", 13),
        ("设计师", "设计", 10), ("ui", "设计", 8), ("ux", "设计", 8), ("设计", "设计", 6),
        // 项目管理
        ("项目经理", "项目管理", 14), ("项目管理", "项目管理", 13), ("pmo", "项目管理", 12),
        ("项目总监", "项目管理", 12), ("研发经理", "项目管理", 10), ("技术经理", "项目管理", 10),
        ("技术总监", "项目管理", 12), ("研发总监", "项目管理", 12), ("技术专家", "项目管理", 10),
        // 安全
        ("安全工程师", "安全", 14), ("渗透测试", "安全", 14), ("信息安全", "安全", 13),
        ("网络安全", "安全", 12), ("安全运维", "安全", 12), ("等保", "安全", 9), ("安全", "安全", 9),
    ]

    /// 只用于文件名 / 明确的「求职意向」短语；不参与正文整篇扫描
    private static let techKeywords: [(keyword: String, direction: String, weight: Int)] = [
        ("java", "后端", 7), ("python", "后端", 6), ("golang", "后端", 8), ("go语言", "后端", 8),
        ("go开发", "后端", 10), ("php", "后端", 8), ("node.js", "后端", 8), ("nodejs", "后端", 8),
        ("c++", "后端", 8), ("c#", "后端", 8), (".net", "后端", 8), ("spring", "后端", 5), ("微服务", "后端", 4),
        ("vue", "前端", 6), ("react", "前端", 6), ("angular", "前端", 6),
        ("h5", "前端", 6), ("小程序", "前端", 6), ("javascript", "前端", 6), ("typescript", "前端", 6),
    ]

    private static let noisePhrases = [
        "个人简历", "求职简历", "简历", "应聘", "求职", "resume", "curriculum vitae", "cv",
        "最新", "完整版", "修改版", "副本", "终版", "最终版", "排版", "新版", "旧版", "模板",
        "姓名", "电话", "联系方式", "版本", "候选人", "应聘者", "无名", "未命名",
    ]

    /// 岗位/公司/修饰词：不能当姓名（「高级Java 工程师」「产品经理（需有医学背景）」）
    private static let nameStopwords: Set<String> = [
        "高级", "资深", "初级", "中级", "专家", "工程师", "程师", "工程", "开发", "研发",
        "经理", "主管", "总监", "架构师", "架构", "实习", "全职", "兼职", "校招", "社招",
        "简历", "候选人", "应聘者", "推荐", "报告", "产品", "测试", "后端", "前端", "运维",
        "算法", "数据", "设计", "安全", "项目", "医学", "背景", "公司", "科技", "有限",
        "集团", "股份", "技术", "软件", "中心", "部门", "事业部", "岗位", "职位", "招聘",
        "负责人", "助理", "技术总监", "研发总监", "技术专家", "总监", "总裁", "副总", "总经理",
    ]

    /// 常见城市：文件名里出现城市时不能把它当姓名（「上海-后端-张三.pdf」）
    private static let cityNames: Set<String> = [
        "北京", "上海", "广州", "深圳", "杭州", "武汉", "成都", "南京", "苏州", "西安",
        "长沙", "合肥", "厦门", "福州", "济南", "青岛", "郑州", "重庆", "天津", "东莞",
        "佛山", "宁波", "无锡", "大连", "沈阳", "哈尔滨", "昆明", "南昌", "贵阳", "石家庄",
    ]

    // MARK: 对外入口

    /// 文件名优先、正文兜底。文件名里写明的岗位是投递者自己的命名，比正文里的技能词更可信。
    static func guess(fileName: String, text: String) -> ResumePositionGuess {
        if let f = guessFromFileName(fileName) {
            return ResumePositionGuess(direction: f.direction, title: f.title, source: "文件名")
        }
        if let c = guessFromContent(text) {
            return ResumePositionGuess(direction: c.direction, title: c.title, source: "简历内容")
        }
        return ResumePositionGuess()
    }

    /// 给已有数据 / 手工填写的岗位文本归方向（筛选与搜索用，不改库）。
    ///
    /// 带缓存：列表每次重绘会为每个候选人算方向，筛选菜单还要再算 13 遍；
    /// 一次匹配要扫上百个关键词（英文关键词每次编译正则），142 份简历×13 类就是
    /// 一秒级的卡顿。岗位文本的取值集合很小，缓存后重复调用是字典命中。
    private static var directionCache: [String: String] = [:]
    private static let directionCacheLock = NSLock()

    static func direction(raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return other }

        directionCacheLock.lock()
        if let cached = directionCache[t] {
            directionCacheLock.unlock()
            return cached
        }
        directionCacheLock.unlock()

        let result: String
        if let m = bestMatch(in: t, includeTech: true) {
            result = m.direction
        } else {
            result = directions.contains(t) ? t : other
        }

        directionCacheLock.lock()
        directionCache[t] = result
        directionCacheLock.unlock()
        return result
    }

    // MARK: 文件名

    private static func guessFromFileName(_ fileName: String) -> (direction: String, title: String)? {
        let base = (fileName as NSString).deletingPathExtension
        let normalized = normalize(base)
        var best: (direction: String, title: String, score: Int)?
        for raw in normalized.components(separatedBy: .whitespacesAndNewlines) {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { continue }
            guard let m = bestMatch(in: token, includeTech: true) else { continue }
            if m.score > (best?.score ?? 0) {
                let hit = title(for: m.keyword, in: token)
                best = (m.direction, hit.isEmpty ? m.keyword : hit, m.score)
            }
        }
        guard let best else { return nil }
        return (best.direction, String(best.title.prefix(24)))
    }

    // MARK: 正文

    private static func guessFromContent(_ text: String) -> (direction: String, title: String)? {
        let head = String(text.prefix(3000))
        guard !head.isEmpty else { return nil }

        // 1) 明确写了「求职意向 / 应聘岗位 / 期望职位」的行，最可信
        var fallbackTitle = ""
        for label in intentLabels {
            let pattern = "\(label)\\s*[:：]?\\s*([^\\n\\r]{1,40})"
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = head as NSString
            for m in re.matches(in: head, range: NSRange(location: 0, length: ns.length)) {
                guard m.numberOfRanges > 1 else { continue }
                let phrase = cleanIntentPhrase(ns.substring(with: m.range(at: 1)))
                guard !phrase.isEmpty else { continue }
                if let hit = bestMatch(in: phrase, includeTech: true) {
                    return (hit.direction, phrase)
                }
                if fallbackTitle.isEmpty { fallbackTitle = phrase }
            }
        }

        // 2) 正文前 4000 字里只认角色词（技能栈词一律不看，避免「后端简历写了 Vue」误判）
        if let hit = bestMatch(in: head, includeTech: false) {
            return (hit.direction, title(for: hit.keyword, in: head))
        }
        if !fallbackTitle.isEmpty { return (other, fallbackTitle) }
        return nil
    }

    private static let intentLabels = [
        "求职意向岗位", "求职意向", "应聘岗位", "应聘职位", "期望职位", "期望岗位",
        "目标岗位", "意向岗位", "求职岗位", "职位意向", "求职方向", "应聘方向",
        "岗位意向", "期望工作", "求职目标",
    ]

    // MARK: 姓名
    //
    // 文件名有几十种写法：【岗位_城市】姓名 年限.pdf、编号-姓名-岗位-公司.pdf、姓名-岗位.pdf…
    // 原则：先排除「编号 / 岗位词 / 城市 / 年份 / 公司」，再在剩下的片段里优先选中文姓名；
    // 纯英文缩写（IY）只在没有中文姓名时兜底。旧实现取第一个「像名字」的片段，
    // 会把 IY0101 的前缀 IY、高级Java 的「高级」当成姓名，也会把 6 个汉字的说明当名字。

    static func personName(fromFileName fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension
        let normalized = normalize(base)
        let tokens = normalized.components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // 文件名里的公司名（「玉京（深圳）医学科技有限公司」）不能被当成人名：
        // 岗位词之后的 3 个 token 内、紧跟「公司/集团」的中文片段，视为公司名跳过。
        var lastRoleIndex = -1
        for (i, token) in tokens.enumerated() where bestMatch(in: token, includeTech: true) != nil {
            lastRoleIndex = i
        }
        var companyIndexes = Set<Int>()
        if lastRoleIndex >= 0 {
            for (j, token) in tokens.enumerated() where token.contains("公司") || token.contains("集团") {
                var k = j - 1
                while k > lastRoleIndex && k >= j - 3 {
                    if isCJK(tokens[k]) { companyIndexes.insert(k) }
                    k -= 1
                }
            }
        }

        var cjkName: String?
        var latinName: String?
        for (i, token) in tokens.enumerated() {
            if companyIndexes.contains(i) { continue }
            guard !isCodeLike(token) else { continue }

            // 「张三后端开发」「后端开发-张三」：岗位词前/后都可能是姓名
            if let m = bestMatch(in: token, includeTech: true),
               let r = range(of: m.keyword, in: token) {
                if cjkName == nil, let n = nameCandidate(String(token[..<r.lowerBound])), isCJK(n) { cjkName = n }
                if cjkName == nil, let n = nameCandidate(String(token[r.upperBound...])), isCJK(n) { cjkName = n }
                continue
            }
            guard let n = nameCandidate(token) else { continue }
            if isCJK(n) {
                if cjkName == nil { cjkName = n }
            } else if latinName == nil {
                latinName = n
            }
        }
        if let name = cjkName ?? latinName { return name }
        let fallback = cleanedToken(normalized)
        return isPlausibleName(fallback) ? String(fallback.prefix(12)) : ""
    }

    /// 文件名里的编号（IY0101 / EF0075）：姓名不可识别时用它区分档案，避免全部叫「未命名」
    static func codeFromFileName(_ fileName: String) -> String {
        firstMatch(of: #"[A-Za-z]{2,6}\d{2,}"#, in: fileName) ?? ""
    }

    /// 旧姓名是不是文件名里的公司名（「玉京」）；用于一次性修复历史导入数据
    static func isCompanyLike(_ name: String, in fileName: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isCJK(t), t.count >= 2, let r = fileName.range(of: t) else { return false }
        guard let c = fileName.range(of: "公司") ?? fileName.range(of: "集团"), c.lowerBound > r.upperBound else { return false }
        let between = String(fileName[r.upperBound..<c.lowerBound])
        guard between.count <= 20 else { return false }
        return bestMatch(in: between, includeTech: true) == nil
    }

    /// 简历正文里的姓名：兼容「姓名：张三」「姓 ___ 名：郝珍珍 _ (IY0009)」这类推荐报告表格
    static func nameFromContent(_ text: String) -> String? {
        let head = String(text.prefix(2000))
        let patterns = [
            #"姓[\s_\-—]*名[\s_\-—]*[:：]?[\s_\-—]*([\u4e00-\u9fa5]{2,4})"#,
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            let ns = head as NSString
            for m in re.matches(in: head, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
                let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if isPlausibleName(name) { return name }
            }
        }
        return nil
    }

    /// 旧姓名是否「明显不是人名」：用于一次性修复历史导入数据；手工改过的正常姓名不动
    static func isSuspiciousName(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        if t == "未命名" || t == "候选人" || t == "简历" || t == "应聘者" { return true }
        if nameStopwords.contains(t) || cityNames.contains(t) { return true }
        if isCJK(t) {
            if t.count > 4 { return true }
            if hasCityPrefix(t) { return true }
            if direction(raw: t) != other { return true }
            if t.contains("公司") || t.contains("科技") || t.contains("医学") || t.contains("学院") || t.contains("大学") { return true }
            return false
        }
        if isLatinName(t) {
            // IY / ABC 这类全大写短缩写是编号前缀；job 这类小写词是文件名噪声
            if t == t.uppercased(), t.count <= 4 { return true }
            if t == t.lowercased() { return true }
        }
        return false
    }

    /// 能否作为最终姓名落库（防止把「医学科技有限公司」这类片段写进姓名）
    static func isPlausibleName(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        if isCJK(t) {
            return t.count >= 2 && t.count <= 4
                && !nameStopwords.contains(t) && !cityNames.contains(t)
                && !hasCityPrefix(t)
                && !t.contains("公司") && !t.contains("科技") && !t.contains("医学")
                && !t.contains("学院") && !t.contains("大学") && !t.contains("集团")
                && direction(raw: t) == other
        }
        return isLatinName(t)
    }

    /// IY0101 / A001 / 2024001 这类编号片段
    private static func isCodeLike(_ token: String) -> Bool {
        if token.range(of: #"^[A-Za-z]{1,6}[-_]?\d{2,}$"#, options: .regularExpression) != nil { return true }
        if token.range(of: #"^\d+$"#, options: .regularExpression) != nil { return true }
        return false
    }

    // MARK: 联系方式 / 年限

    static func phone(in text: String) -> String {
        firstMatch(of: #"1[3-9]\d{9}"#, in: text) ?? ""
    }

    static func email(in text: String) -> String {
        firstMatch(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, in: text) ?? ""
    }

    static func years(in text: String) -> String {
        let head = String(text.prefix(2500))
        let patterns = [
            #"(?:工作年限|工作经验)\s*[:：]?\s*(\d{1,2})\s*年"#,
            #"(\d{1,2})\s*年(?:以上)?(?:工作)?经验"#,
        ]
        for p in patterns {
            if let s = firstMatch(of: p, in: head, group: 1), let n = Int(s), n >= 0, n <= 40 {
                return String(n)
            }
        }
        return ""
    }

    static func firstMatch(of pattern: String, in text: String, group: Int = 0) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > group else { return nil }
        let r = m.range(at: group)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r)
    }

    // MARK: 匹配内核

    private static func bestMatch(in text: String, includeTech: Bool) -> (direction: String, keyword: String, score: Int)? {
        var best: (direction: String, keyword: String, score: Int, offset: Int)?
        func consider(_ entry: (keyword: String, direction: String, weight: Int)) {
            guard let r = range(of: entry.keyword, in: text) else { return }
            let offset = text.distance(from: text.startIndex, to: r.lowerBound)
            // 同权重取文中更靠前的（简历标题/求职意向通常在最前）；权重优先压过技术栈词
            if entry.weight > (best?.score ?? 0) || (entry.weight == (best?.score ?? -1) && offset < (best?.offset ?? .max)) {
                best = (entry.direction, entry.keyword, entry.weight, offset)
            }
        }
        for entry in roleKeywords { consider(entry) }
        if includeTech { for entry in techKeywords { consider(entry) } }
        guard let best else { return nil }
        return (best.direction, best.keyword, best.score)
    }

    /// 英文按词边界匹配（「go开发」不能命中「Django开发」，「ui」不能命中「build」）；
    /// 纯中文关键词直接包含匹配。中英混排（go开发 / h5开发）按英文那一侧加边界。
    private static func range(of keyword: String, in text: String) -> Range<String.Index>? {
        guard let first = keyword.unicodeScalars.first, let last = keyword.unicodeScalars.last else { return nil }
        let startsWord = first.isASCII && CharacterSet.alphanumerics.contains(first)
        let endsWord = last.isASCII && CharacterSet.alphanumerics.contains(last)
        guard startsWord || endsWord else { return text.range(of: keyword, options: .caseInsensitive) }

        let escaped = NSRegularExpression.escapedPattern(for: keyword)
        var pattern = "(?i)"
        if startsWord { pattern += "(?<![A-Za-z0-9])" }
        pattern += escaped
        if endsWord { pattern += "(?![A-Za-z0-9])" }
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let r = Range(m.range, in: text) else { return nil }
        return r
    }

    private static func title(for keyword: String, in text: String) -> String {
        if let r = range(of: keyword, in: text) { return String(text[r]) }
        return keyword
    }

    // MARK: 清洗

    private static func normalize(_ s: String) -> String {
        var t = s
        for ch in "-—_·,，、.;；:：()（）[]【】{}「」<>《》|/\\\t\n\r" {
            t = t.replacingOccurrences(of: String(ch), with: " ")
        }
        return t
    }

    private static func cleanedToken(_ s: String) -> String {
        var t = s
        for noise in noisePhrases { t = t.replacingOccurrences(of: noise, with: " ", options: .caseInsensitive) }
        t = t.replacingOccurrences(of: "的", with: " ")
        t = t.replacingOccurrences(of: "年", with: " ")
        t = t.replacingOccurrences(of: #"\d{4}\s*[-~至]\s*\d{4}"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\d+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func cleanIntentPhrase(_ s: String) -> String {
        var t = s
        let cutters = ["|", "｜", "/", "\\", "，", ",", "；", ";", "·", "•", "（", "(", "【", "[", "】", "]", "？", "?",
                       "期望", "薪资", "到岗", "地点", "城市", "电话", "手机", "年龄", "学历"]
        for c in cutters {
            if let r = t.range(of: c) { t = String(t[..<r.lowerBound]) }
        }
        for tail in ["岗位", "职位", "方向"] where t.hasSuffix(tail) {
            t = String(t.dropLast(tail.count))
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return String(t.prefix(30))
    }

    private static func nameCandidate(_ s: String) -> String? {
        let t = cleanedToken(s)
        guard !t.isEmpty, !cityNames.contains(t), !hasCityPrefix(t), !isNoise(t) else { return nil }
        if isCJK(t) { return (t.count >= 2 && t.count <= 4) ? t : nil }
        return isLatinName(t) ? t : nil
    }

    private static func isNoise(_ s: String) -> Bool {
        let lower = s.lowercased()
        return noisePhrases.contains { lower == $0.lowercased() } || nameStopwords.contains(s)
    }

    /// 「上海道也」「深圳华大」这类以城市开头的片段通常是公司名，不是人名
    private static func hasCityPrefix(_ s: String) -> Bool {
        cityNames.contains { s.hasPrefix($0) && s.count > $0.count }
    }

    private static func isCJK(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
    }

    /// 只认 ASCII 字母：汉字的 CharacterSet.letters 判定同样为真，之前会把 6 个汉字的说明当成英文名
    private static func isLatinName(_ s: String) -> Bool {
        guard s.count >= 2, s.count <= 24 else { return false }
        return s.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.letters.contains($0) }
    }
}
