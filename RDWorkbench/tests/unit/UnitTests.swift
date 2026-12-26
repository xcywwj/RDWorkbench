import Foundation

// MARK: - 极简断言框架
//
// 为什么不用 XCTest：本仓库没有 SwiftPM 测试目标（swiftc 直编译），
// 这里用「全部源码 + 本文件」编译成一个临时命令行二进制，跑完以退出码表达成败。
// 只调用纯函数：不启动 UI、不打开 workbench.db、不联网。

enum WBHarness {
    static var pass = 0
    static var fail = 0
    static var skip = 0

    private static func oneLine(_ s: String, _ max: Int = 260) -> String {
        var t = s.replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
        if t.count > max { t = String(t.prefix(max)) + "…" }
        return t
    }

    static func group(_ name: String) { print("\n# \(name)") }

    static func check(_ name: String, _ cond: Bool, _ detail: @autoclosure () -> String = "") {
        if cond {
            pass += 1
            print("  PASS \(name)")
        } else {
            fail += 1
            let d = detail()
            print("  FAIL \(name)" + (d.isEmpty ? "" : " — \(oneLine(d))"))
        }
    }

    static func eq<T: Equatable>(_ name: String, _ got: T, _ want: T) {
        check(name, got == want,
              "want=\(oneLine(String(describing: want))) got=\(oneLine(String(describing: got)))")
    }

    static func contains(_ name: String, _ text: String, _ needle: String) {
        check(name, text.contains(needle), "want=包含 \(oneLine(needle)) got=\(oneLine(text))")
    }

    static func notContains(_ name: String, _ text: String, _ needle: String) {
        check(name, !text.contains(needle), "不应包含 \(oneLine(needle)) got=\(oneLine(text))")
    }

    static func skip(_ name: String, _ reason: String) {
        skip += 1
        print("  SKIP \(name) — \(reason)")
    }

    static func matches(_ name: String, _ text: String, _ pattern: String) {
        let ok = text.range(of: pattern, options: .regularExpression) != nil
        check(name, ok, "want 匹配 /\(pattern)/ got=\(oneLine(text))")
    }
}

// MARK: - 各组断言

@main
struct WBUnitTests {

    static func main() {
        let started = Date()
        print("== RDWorkbench 纯逻辑单测（无 UI / 无数据库 / 无网络）==")

        secretVaultTests()
        mailMimeTests()
        parseDiffTests()
        localGitTests()
        dateUtilTests()
        taskStatusTests()
        markdownTests()
        feishuCardTests()
        chatChannelTests()
        skillFileTests()
        localToolsTests()
        autopilotTests()
        resumeBatchTests()
        residentTests()
        briefingTests()
        quietHoursTests()

        let secs = String(format: "%.2f", Date().timeIntervalSince(started))
        print("\nUNIT RESULT pass=\(WBHarness.pass) fail=\(WBHarness.fail) skip=\(WBHarness.skip) duration=\(secs)s")
        Foundation.exit(WBHarness.fail == 0 ? 0 : 1)
    }

    // MARK: 12. 7×24 常驻（防睡眠配置 / LaunchAgent plist 生成）
    //
    // 只测纯函数：不写 plist、不调 launchctl、不碰 DB。

    // MARK: 13. 简历批量导入（岗位方向识别 / 姓名 / 联系方式 / 批量收集）
    //
    // 只测纯逻辑与一份临时 txt 的解析（ResumeParser 的文本通道），不打开 workbench.db、不启动 UI。
    static func resumeBatchTests() {
        WBHarness.group("岗位方向：文件名（带岗位 / 无岗位 / 首位是城市）")
        func fileGuess(_ name: String) -> ResumePositionGuess {
            ResumePosition.guess(fileName: name, text: "")
        }
        WBHarness.eq("张三-后端开发-5年", fileGuess("张三-后端开发-5年.pdf").direction, "后端")
        WBHarness.eq("李四_前端开发工程师_2024", fileGuess("李四_前端开发工程师_2024.pdf").direction, "前端")
        WBHarness.eq("王五(运维)", fileGuess("王五(运维).docx").direction, "运维")
        WBHarness.eq("赵六-测试开发", fileGuess("赵六-测试开发.pdf").direction, "测试")
        WBHarness.eq("钱七-Java开发", fileGuess("钱七-Java开发-13年.pdf").direction, "后端")
        WBHarness.eq("孙八-全栈工程师", fileGuess("孙八-全栈工程师.pdf").direction, "全栈")
        WBHarness.eq("周九-IOS开发", fileGuess("周九-IOS开发.pdf").direction, "移动端")
        WBHarness.eq("吴十-算法工程师", fileGuess("吴十-算法工程师.pdf").direction, "算法")
        WBHarness.eq("郑十一-数据分析", fileGuess("郑十一-数据分析.pdf").direction, "数据")
        WBHarness.eq("李四-产品经理", fileGuess("李四-产品经理.pdf").direction, "产品")
        WBHarness.eq("王五-项目经理", fileGuess("王五-项目经理.pdf").direction, "项目管理")
        WBHarness.eq("赵六-UI设计师", fileGuess("赵六-UI设计师.pdf").direction, "设计")
        WBHarness.eq("陈七-运维开发工程师（不是后端）", fileGuess("陈七-运维开发工程师.pdf").direction, "运维")
        WBHarness.eq("刘八-测试工程师（不是后端）", fileGuess("刘八-测试工程师.pdf").direction, "测试")
        WBHarness.eq("Django开发不命中 go开发", fileGuess("Django开发.pdf").direction, "其他")
        WBHarness.eq("销售简历归其他", fileGuess("韩九-销售经理.pdf").direction, "其他")
        WBHarness.eq("文件名来源", fileGuess("张三-后端开发.pdf").source, "文件名")
        WBHarness.eq("保留原始岗位名", fileGuess("钱七-Java开发.pdf").title, "Java开发")

        WBHarness.group("岗位方向：从文件名取姓名")
        WBHarness.eq("姓名在前", ResumePosition.personName(fromFileName: "张三-后端开发-5年.pdf"), "张三")
        WBHarness.eq("姓名在后", ResumePosition.personName(fromFileName: "后端开发-李四.pdf"), "李四")
        WBHarness.eq("无分隔符", ResumePosition.personName(fromFileName: "王五前端开发.pdf"), "王五")
        WBHarness.eq("城市不当姓名", ResumePosition.personName(fromFileName: "上海-后端-张三.pdf"), "张三")
        WBHarness.eq("候选人不是姓名", ResumePosition.personName(fromFileName: "候选人简历.pdf") == "候选人", false)
        WBHarness.eq("编号前缀不吞成 IY",
                     ResumePosition.personName(fromFileName: "IY0101-伍岳林-Java开发工程师-玉京（深圳）医学科技有限公司-1.pdf"), "伍岳林")
        WBHarness.eq("括号里是说明不是姓名",
                     ResumePosition.personName(fromFileName: "【产品经理（需有医学背景）_深圳】孙雪 6年.pdf"), "孙雪")
        WBHarness.eq("高级修饰词不是姓名",
                     ResumePosition.personName(fromFileName: "【高级Java 工程师 _ 深圳15-25K】李颖 3年.pdf"), "李颖")
        WBHarness.eq("工程师被空格拆开也不误取",
                     ResumePosition.personName(fromFileName: "【高级Java工 程师 _ 深圳15-25K】林伟广 5年.pdf"), "林伟广")
        WBHarness.eq("推荐报告姓名带下划线",
                     ResumePosition.nameFromContent("候选人推荐报告\n姓 ___ 名： 郝珍珍 _ (IY0009)") ?? "", "郝珍珍")
        WBHarness.eq("IY 是可修复的可疑姓名", ResumePosition.isSuspiciousName("IY"), true)
        WBHarness.eq("高级 是可修复的可疑姓名", ResumePosition.isSuspiciousName("高级"), true)
        WBHarness.eq("六字说明是可修复的可疑姓名", ResumePosition.isSuspiciousName("需有医学背景"), true)
        WBHarness.eq("正常中文姓名不误判", ResumePosition.isSuspiciousName("候选人"), false)
        WBHarness.eq("公司名不能作为姓名", ResumePosition.isPlausibleName("医学科技有限公司"), false)
        WBHarness.eq("51job 前缀不吞成 job",
                     ResumePosition.personName(fromFileName: "51job_邓正才_运维工程师(995655428).pdf"), "邓正才")
        WBHarness.eq("公司名不当姓名（推荐报告）",
                     ResumePosition.personName(fromFileName: "上海高凡人才推荐[EF0075]-高级Java工程师-玉京（深圳）医学科技有限公司(1).pdf"), "")
        WBHarness.eq("编号可作兜底", ResumePosition.codeFromFileName("上海高凡人才推荐[EF0075]-高级Java工程师.pdf"), "EF0075")
        WBHarness.eq("识别文件名里的公司名", ResumePosition.isCompanyLike("玉京", in: "高级Java工程师-玉京（深圳）医学科技有限公司.pdf"), true)
        WBHarness.eq("岗位词在姓名和公司之间不误判", ResumePosition.isCompanyLike("张三", in: "张三-后端开发-某公司.pdf"), false)
        WBHarness.eq("job 是可修复的可疑姓名", ResumePosition.isSuspiciousName("job"), true)
        WBHarness.eq("技术总监是可修复的可疑姓名", ResumePosition.isSuspiciousName("技术总监"), true)
        WBHarness.eq("城市开头的片段不当姓名",
                     ResumePosition.personName(fromFileName: "Java开发工程师-玉京（深圳）医学科技有限公司-上海道也(1).pdf"), "")
        WBHarness.eq("城市开头的旧姓名可修复", ResumePosition.isSuspiciousName("上海道也"), true)
        WBHarness.eq("城市开头的片段不可作为姓名落库", ResumePosition.isPlausibleName("上海道也"), false)

        WBHarness.group("岗位方向：正文（求职意向 / 应聘岗位）")
        let text1 = "姓名：张三\n求职意向：后端开发工程师\n工作经历：XXX 公司"
        let g1 = ResumePosition.guess(fileName: "张三.pdf", text: text1)
        WBHarness.eq("正文求职意向", g1.direction, "后端")
        WBHarness.eq("正文来源", g1.source, "简历内容")
        WBHarness.eq("正文姓名优先", ResumePosition.nameFromContent(text1) ?? "", "张三")
        WBHarness.eq("应聘岗位：测试开发",
                     ResumePosition.guess(fileName: "简历.pdf", text: "应聘岗位：测试开发").direction, "测试")
        WBHarness.eq("期望职位：前端开发（上海）",
                     ResumePosition.guess(fileName: "简历.pdf", text: "期望职位：前端开发（上海）").direction, "前端")
        WBHarness.eq("求职意向：Java 开发工程师",
                     ResumePosition.guess(fileName: "简历.pdf", text: "求职意向：Java 开发工程师").direction, "后端")

        WBHarness.group("岗位方向：正文技能词不误判")
        let backend = "张三\n技能：Java、Vue、React、Spring Cloud\n工作经历：某公司 后端开发 5 年"
        WBHarness.eq("后端简历写了 Vue 仍是后端",
                     ResumePosition.guess(fileName: "张三.pdf", text: backend).direction, "后端")
        let onlySkills = "李四\n熟练掌握 Vue、React、TypeScript"
        WBHarness.eq("只有技能词不猜方向",
                     ResumePosition.guess(fileName: "李四.pdf", text: onlySkills).direction, "其他")

        WBHarness.group("岗位方向：已有岗位文本归方向（筛选口径）")
        WBHarness.eq("全栈工程师", ResumePosition.direction(raw: "全栈工程师"), "全栈")
        WBHarness.eq("SRE", ResumePosition.direction(raw: "SRE"), "运维")
        WBHarness.eq("数据分析师", ResumePosition.direction(raw: "数据分析师"), "数据")
        WBHarness.eq("空岗位归其他", ResumePosition.direction(raw: "  "), "其他")
        WBHarness.eq("无法识别归其他", ResumePosition.direction(raw: "销售经理"), "其他")

        WBHarness.group("联系方式 / 工作年限")
        let contact = "电话 13800138000 邮箱 zhangsan@example.com 5 年工作经验"
        WBHarness.eq("手机号", ResumePosition.phone(in: contact), "13800138000")
        WBHarness.eq("邮箱", ResumePosition.email(in: contact), "zhangsan@example.com")
        WBHarness.eq("年限", ResumePosition.years(in: "工作年限：8 年"), "8")
        WBHarness.eq("无手机号不硬造", ResumePosition.phone(in: "没有联系方式"), "")

        WBHarness.group("批量导入：文件夹递归收集与格式过滤")
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wb-batch-test-\(UUID().uuidString)", isDirectory: true)
        let sub = dir.appendingPathComponent("2024", isDirectory: true)
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let txt = dir.appendingPathComponent("张三-后端开发.txt")
        let txt2 = sub.appendingPathComponent("李四-前端开发.txt")
        let zip = dir.appendingPathComponent("附件.zip")
        try? "姓名：张三\n求职意向：后端开发\n".write(to: txt, atomically: true, encoding: .utf8)
        try? "姓名：李四\n应聘岗位：前端开发\n".write(to: txt2, atomically: true, encoding: .utf8)
        try? Data([0x50, 0x4B]).write(to: zip)
        let collected = ResumeBatchAnalyzer.collect(urls: [dir])
        WBHarness.eq("递归收集 2 份简历", collected.count, 2)
        WBHarness.check("zip 被过滤", !collected.contains { $0.pathExtension == "zip" })
        WBHarness.eq("收集两份不同文件", Set(collected.map { $0.lastPathComponent }).count, 2)

        WBHarness.group("批量导入：单份分析（txt 全链路）")
        let a = ResumeBatchAnalyzer.analyze(url: txt)
        WBHarness.eq("分析成功", a.ok, true)
        WBHarness.eq("分析姓名", a.name, "张三")
        WBHarness.eq("分析岗位", a.position, "后端")
        WBHarness.eq("正文非空", a.chars > 0, true)
        WBHarness.eq("正文内容带求职意向", a.text.contains("后端开发"), true)
        try? fm.removeItem(at: dir)

        WBHarness.group("批量导入：不支持格式直接跳过")
        let bad = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("x.zip")
        try? Data([0x50, 0x4B]).write(to: bad)
        let ba = ResumeBatchAnalyzer.analyze(url: bad)
        WBHarness.eq("zip 不解析", ba.ok, false)
        WBHarness.eq("zip 提示格式", ba.warning, "不支持的文件格式")
        try? fm.removeItem(at: bad)
    }

    static func residentTests() {
        WBHarness.group("PowerGuard 防睡眠开关解析")
        WBHarness.eq("无 meta 默认开启", PowerGuard.enabled(pref: nil), true)
        WBHarness.eq("空串按默认开启", PowerGuard.enabled(pref: ""), true)
        WBHarness.eq("1 = 开", PowerGuard.enabled(pref: "1"), true)
        WBHarness.eq("0 = 关", PowerGuard.enabled(pref: "0"), false)
        WBHarness.eq("其它值按开（不误伤旧配置）", PowerGuard.enabled(pref: "yes"), true)

        WBHarness.group("ResidentGuard plist 生成")
        let xml = ResidentGuard.plistXML(
            executablePath: "/Applications/研发管理工作台.app/Contents/MacOS/研发管理工作台",
            stdoutPath: "/tmp/g.out.log",
            stderrPath: "/tmp/g.err.log")
        // 结构断言去掉空白再比对，避免因缩进变化误报
        let flat = xml.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\t", with: "")
        WBHarness.contains("含 Label", flat, "<key>Label</key><string>\(ResidentGuard.label)</string>")
        WBHarness.contains("含可执行路径", flat, "研发管理工作台.app/Contents/MacOS/研发管理工作台")
        WBHarness.contains("RunAtLoad 开", flat, "<key>RunAtLoad</key><true/>")
        WBHarness.contains("KeepAlive SuccessfulExit=false", flat, "<key>SuccessfulExit</key><false/>")
        WBHarness.contains("仅 GUI 会话（Aqua）", flat, "<key>LimitLoadToSessionType</key><string>Aqua</string>")
        WBHarness.contains("有 ThrottleInterval", flat, "<key>ThrottleInterval</key><integer>20</integer>")
        WBHarness.contains("stdout 路径", flat, "/tmp/g.out.log")
        WBHarness.contains("stderr 路径", flat, "/tmp/g.err.log")
        WBHarness.check("以 </plist> 结尾", xml.hasSuffix("</plist>"), xml)

        WBHarness.group("ResidentGuard XML 转义")
        WBHarness.eq("& 转义", ResidentGuard.xmlEscape("a&b"), "a&amp;b")
        WBHarness.eq("< > 转义", ResidentGuard.xmlEscape("<x>"), "&lt;x&gt;")
        WBHarness.eq("中文不动", ResidentGuard.xmlEscape("研发&测试"), "研发&amp;测试")
        let escaped = ResidentGuard.plistXML(executablePath: "/tmp/a&b/<c>.app/x",
                                             stdoutPath: "/tmp/o", stderrPath: "/tmp/e")
        WBHarness.notContains("路径已转义，不出现裸 &", escaped, "a&b")
        WBHarness.contains("转义后可见", escaped, "a&amp;b")
    }

    // MARK: 13. 晨报 / 收工（P1）
    //
    // 只测纯函数：时间窗口、标题、摘要行、slug 映射；不联网、不落库、不调 AI。
    static func briefingTests() {
        WBHarness.group("BriefingMode 映射")
        WBHarness.eq("晨报 slug", BriefingMode.morning.slug, "morning-brief")
        WBHarness.eq("收工 slug", BriefingMode.evening.slug, "evening-wrap")
        WBHarness.eq("slug → 晨报", BriefingMode.fromSlug("morning-brief")?.rawValue ?? "nil", "morning")
        WBHarness.eq("slug → 收工", BriefingMode.fromSlug("evening-wrap")?.rawValue ?? "nil", "evening")
        WBHarness.eq("未知 slug 返回 nil", BriefingMode.fromSlug("mail-sync") == nil, true)
        WBHarness.eq("晨报 reportKind", BriefingMode.morning.reportKind, "晨报")
        WBHarness.eq("收工 reportKind", BriefingMode.evening.reportKind, "工作总结")
        WBHarness.eq("去重键不同", BriefingMode.morning.dedupKey != BriefingMode.evening.dedupKey, true)

        WBHarness.group("晨报/收工「每天固定时间」到点判定")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: hour, minute: minute))!
        }
        // 晨报默认 08:30，补跑窗口 4 小时
        WBHarness.eq("08:29 未到点", MorningBrief.due(now: at(8, 29), startMinutes: 8 * 60 + 30, maxDelayMinutes: 240, calendar: cal), false)
        WBHarness.eq("08:30 到点", MorningBrief.due(now: at(8, 30), startMinutes: 8 * 60 + 30, maxDelayMinutes: 240, calendar: cal), true)
        WBHarness.eq("09:10 到点（补跑）", MorningBrief.due(now: at(9, 10), startMinutes: 8 * 60 + 30, maxDelayMinutes: 240, calendar: cal), true)
        WBHarness.eq("12:29 仍在窗口", MorningBrief.due(now: at(12, 29), startMinutes: 8 * 60 + 30, maxDelayMinutes: 240, calendar: cal), true)
        WBHarness.eq("12:30 窗口结束", MorningBrief.due(now: at(12, 30), startMinutes: 8 * 60 + 30, maxDelayMinutes: 240, calendar: cal), false)
        WBHarness.eq("前一天 23:00 不会补跑", MorningBrief.due(now: at(23), startMinutes: 8 * 60 + 30, maxDelayMinutes: 240, calendar: cal), false)
        // 收工默认 18:00，补跑窗口 5 小时
        WBHarness.eq("17:59 未到点", MorningBrief.due(now: at(17, 59), startMinutes: 18 * 60, maxDelayMinutes: 300, calendar: cal), false)
        WBHarness.eq("18:00 到点", MorningBrief.due(now: at(18), startMinutes: 18 * 60, maxDelayMinutes: 300, calendar: cal), true)
        WBHarness.eq("22:59 仍在窗口", MorningBrief.due(now: at(22, 59), startMinutes: 18 * 60, maxDelayMinutes: 300, calendar: cal), true)
        WBHarness.eq("23:00 窗口结束", MorningBrief.due(now: at(23), startMinutes: 18 * 60, maxDelayMinutes: 300, calendar: cal), false)

        WBHarness.group("晨报/收工默认配置")
        WBHarness.eq("晨报默认 08:30", BriefingMode.morning.defaultTime, "08:30")
        WBHarness.eq("收工默认 18:00", BriefingMode.evening.defaultTime, "18:00")

        WBHarness.group("仅工作日推送：周末不跑晨报/收工")
        // 2026-11-02 周一 / 11-07 周六 / 11-08 周日
        func day(_ y: Int, _ m: Int, _ d: Int, _ forCal: Calendar) -> Date {
            forCal.date(from: DateComponents(year: y, month: m, day: d, hour: 9))!
        }
        WBHarness.eq("周一算工作日", MorningBrief.isWorkday(now: day(2026, 11, 2, cal), calendar: cal), true)
        WBHarness.eq("周五算工作日", MorningBrief.isWorkday(now: day(2026, 11, 6, cal), calendar: cal), true)
        WBHarness.eq("周六不算工作日", MorningBrief.isWorkday(now: day(2026, 11, 7, cal), calendar: cal), false)
        WBHarness.eq("周日不算工作日", MorningBrief.isWorkday(now: day(2026, 11, 8, cal), calendar: cal), false)
        WBHarness.eq("晨报补跑窗口 4 小时", BriefingMode.morning.maxDelayMinutes, 240)
        WBHarness.eq("收工补跑窗口 5 小时", BriefingMode.evening.maxDelayMinutes, 300)
        WBHarness.eq("晨报可选时间含 08:30", BriefingMode.morning.timeChoices.contains(8 * 60 + 30), true)
        WBHarness.eq("收工可选时间含 18:00", BriefingMode.evening.timeChoices.contains(18 * 60), true)

        WBHarness.group("工作时段：只在 09:00–18:00 内检测与推送")
        func atHour(_ h: Int, _ mi: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: h, minute: mi))!
        }
        WBHarness.eq("08:59 上班前不推", MorningBrief.inWorkingHours(now: atHour(8, 59), start: "09:00", end: "18:00", calendar: cal), false)
        WBHarness.eq("09:00 进入工作时段", MorningBrief.inWorkingHours(now: atHour(9), start: "09:00", end: "18:00", calendar: cal), true)
        WBHarness.eq("13:00 工作时段内", MorningBrief.inWorkingHours(now: atHour(13), start: "09:00", end: "18:00", calendar: cal), true)
        WBHarness.eq("17:59 仍在工作时段", MorningBrief.inWorkingHours(now: atHour(17, 59), start: "09:00", end: "18:00", calendar: cal), true)
        // 结束时间按「含」处理：18:00 这个 tick 仍要能跑收工，否则会永远错过（见 MorningBrief.inWorkingHours 注释）
        WBHarness.eq("18:00 边界仍可收工", MorningBrief.inWorkingHours(now: atHour(18), start: "09:00", end: "18:00", calendar: cal), true)
        WBHarness.eq("23:00 夜间不推", MorningBrief.inWorkingHours(now: atHour(23), start: "09:00", end: "18:00", calendar: cal), false)
        // 跨天窗口：22:00–06:00
        WBHarness.eq("跨天 23:00 在窗口内", MorningBrief.inWorkingHours(now: atHour(23), start: "22:00", end: "06:00", calendar: cal), true)
        WBHarness.eq("跨天 05:00 在窗口内", MorningBrief.inWorkingHours(now: atHour(5), start: "22:00", end: "06:00", calendar: cal), true)
        WBHarness.eq("跨天 12:00 在窗口外", MorningBrief.inWorkingHours(now: atHour(12), start: "22:00", end: "06:00", calendar: cal), false)
        // 配置非法（起止相同）时不拦截，别把人挡在外面
        WBHarness.eq("起止相同不拦截", MorningBrief.inWorkingHours(now: atHour(3), start: "09:00", end: "09:00", calendar: cal), true)
        WBHarness.eq("晨报可选时间都早于 12:00", BriefingMode.morning.timeChoices.allSatisfy { $0 < 12 * 60 }, true)
        WBHarness.eq("收工可选时间从 17:00 起", BriefingMode.evening.timeChoices.allSatisfy { $0 >= 17 * 60 }, true)
        WBHarness.eq("时间档位是 30 分钟", BriefingMode.morning.timeChoices.allSatisfy { $0 % 30 == 0 }, true)

        WBHarness.group("晨报/收工标题")
        WBHarness.eq("晨报标题", MorningBrief.title(.morning, today: "2026-11-02"), "晨报·2026-11-02")
        WBHarness.eq("收工标题", MorningBrief.title(.evening, today: "2026-11-02"), "收工·2026-11-02")

        WBHarness.group("报告摘要行")
        WBHarness.eq("取第一行正文", MorningBrief.oneLine("# 今日重点\n- 8:30 站会"), "今日重点")
        WBHarness.eq("跳过空行与列表符", MorningBrief.oneLine("\n\n- 三条待办\n- 第二条"), "三条待办")
        WBHarness.eq("空文本返回空", MorningBrief.oneLine(""), "")
        let long = String(repeating: "很", count: 120)
        WBHarness.eq("超长截断加省略号", MorningBrief.oneLine(long, max: 10).count, 11)
        WBHarness.check("超长以省略号结尾", MorningBrief.oneLine(long, max: 10).hasSuffix("…"),
                        MorningBrief.oneLine(long, max: 10))
    }

    // MARK: 14. 夜间静默 / 飞书断线提示（P2）
    //
    // 只测纯函数：时间段解析与判定、断线提示文案；不碰 DB、不发消息。
    static func quietHoursTests() {
        WBHarness.group("QuietHours 时间解析")
        WBHarness.eq("22:00 → 1320", QuietHours.parseMinutes("22:00") ?? -1, 1320)
        WBHarness.eq("8:5 → 485", QuietHours.parseMinutes("8:5") ?? -1, 485)
        WBHarness.eq("前导空格容忍", QuietHours.parseMinutes(" 09:30 ") ?? -1, 570)
        WBHarness.eq("24:00 非法", QuietHours.parseMinutes("24:00") == nil, true)
        WBHarness.eq("22:60 非法", QuietHours.parseMinutes("22:60") == nil, true)
        WBHarness.eq("abc 非法", QuietHours.parseMinutes("abc") == nil, true)
        WBHarness.eq("空串非法", QuietHours.parseMinutes("") == nil, true)
        WBHarness.eq("format(1320)", QuietHours.format(1320), "22:00")
        WBHarness.eq("format(485)", QuietHours.format(485), "08:05")

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: hour, minute: minute))!
        }
        func quiet(_ hour: Int, _ minute: Int = 0, start: String = "22:00", end: String = "08:00",
                   enabled: Bool = true) -> Bool {
            QuietHours.isQuiet(now: at(hour, minute), enabled: enabled, start: start, end: end, calendar: cal)
        }

        WBHarness.group("QuietHours 跨天窗口 22:00–08:00")
        WBHarness.eq("22:00 开始静默", quiet(22), true)
        WBHarness.eq("23:30 静默", quiet(23, 30), true)
        WBHarness.eq("00:00 静默", quiet(0), true)
        WBHarness.eq("07:59 静默", quiet(7, 59), true)
        WBHarness.eq("08:00 恢复", quiet(8), false)
        WBHarness.eq("21:59 未开始", quiet(21, 59), false)
        WBHarness.eq("12:00 不静默", quiet(12), false)

        WBHarness.group("QuietHours 同日窗口 12:00–14:00")
        WBHarness.eq("11:59 不静默", quiet(11, 59, start: "12:00", end: "14:00"), false)
        WBHarness.eq("12:00 静默", quiet(12, start: "12:00", end: "14:00"), true)
        WBHarness.eq("13:59 静默", quiet(13, 59, start: "12:00", end: "14:00"), true)
        WBHarness.eq("14:00 恢复", quiet(14, start: "12:00", end: "14:00"), false)

        WBHarness.group("QuietHours 关闭 / 异常配置")
        WBHarness.eq("关闭后不静默", quiet(23, enabled: false), false)
        WBHarness.eq("起止相同视为关闭", quiet(23, start: "22:00", end: "22:00"), false)
        WBHarness.eq("非法配置不静默", quiet(23, start: "abc", end: "08:00"), false)

        WBHarness.group("飞书断线提示")
        // 2026-11-08：阈值从 2 分钟提到 30 分钟。原来休眠/切网断十几分钟就推一条，
        // 一天刷出 50 条「刚才和飞书断开了」，把对话淹没。
        WBHarness.eq("5 分钟不提示", FeishuService.shouldNotifyOffline(gap: 300), false)
        WBHarness.eq("29 分钟不提示", FeishuService.shouldNotifyOffline(gap: 29 * 60), false)
        WBHarness.eq("30 分钟提示", FeishuService.shouldNotifyOffline(gap: 30 * 60), true)
        WBHarness.eq("1 小时提示", FeishuService.shouldNotifyOffline(gap: 3600), true)
        WBHarness.contains("10 分钟文案", FeishuService.offlineNoticeText(gap: 600), "10 分钟")
        WBHarness.contains("不足 1 分钟按 1 分钟", FeishuService.offlineNoticeText(gap: 30), "1 分钟")
        WBHarness.contains("提示重发", FeishuService.offlineNoticeText(gap: 600), "重发")
        // 断线提示也受静默/工作时段约束：凌晨、周末、下班后都不打扰
        func sunday3am(_ c: Calendar) -> Date {
            c.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 3))!
        }
        func monday3am(_ c: Calendar) -> Date {
            c.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 3))!
        }
        func monday10am(_ c: Calendar) -> Date {
            c.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 10))!
        }
        WBHarness.eq("深夜静默期不推断线提示", FeishuService.allowedAt(now: monday3am(cal), calendar: cal), false)
        WBHarness.eq("周末不推断线提示", FeishuService.allowedAt(now: sunday3am(cal), calendar: cal), false)
        WBHarness.eq("工作时段内才推", FeishuService.allowedAt(now: monday10am(cal), calendar: cal), true)

        WBHarness.group("报告纯文本化（通知/纯文本兜底用）")
        WBHarness.eq("行内加粗/代码去掉", MorningBrief.plainInline("**今日重点**：`fmtFen` 修复"),
                     "今日重点：fmtFen 修复")
        WBHarness.eq("链接转文字", MorningBrief.plainInline("[文档](https://x.y) 已更新"), "文档 已更新")
        WBHarness.eq("oneLine 去标题与加粗", MorningBrief.oneLine("## **重点** 做三件事"), "重点 做三件事")
    }

    // MARK: 1. SecretVault
    //
    // SecretVault 把密钥写到 ~/Library/Application Support/RDWorkbench_lw/vault.key，
    // 所以必须用一次性 CFFIXED_USER_HOME 启动（run-unit-tests.sh 已强制设置）。
    // 真实目录检测不通过时只跳过「涉及密钥」的断言，绝不在用户目录生成/读取密钥。
    static func secretVaultTests() {
        WBHarness.group("SecretVault（AES-GCM 凭据加密）")
        WBHarness.eq("prefix 常量", SecretVault.prefix, "enc:v1:")
        WBHarness.eq("isSealed 识别密文", SecretVault.isSealed("enc:v1:AAAA"), true)
        WBHarness.eq("isSealed 拒绝普通明文", SecretVault.isSealed("sk-123"), false)
        WBHarness.eq("isSealed 拒绝空串", SecretVault.isSealed(""), false)
        WBHarness.eq("metaKeys 含 ai_api_key", SecretVault.metaKeys.contains("ai_api_key"), true)
        WBHarness.eq("metaKeys 含 feishu_app_secret", SecretVault.metaKeys.contains("feishu_app_secret"), true)
        WBHarness.eq("空串 seal 原样返回", SecretVault.seal(""), "")

        let isoHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] ?? ""
        let keyPath = SecretVault.keyPath
        guard !isoHome.isEmpty, keyPath.hasPrefix(isoHome + "/") else {
            WBHarness.skip("seal→open 往返", "vault.key 路径不在一次性 HOME 内（\(keyPath)）；请用 run-unit-tests.sh 运行")
            WBHarness.skip("密文前缀/幂等/篡改", "同上，避免污染真实 ~/Library/Application Support/RDWorkbench_lw")
            return
        }

        let plain = "sk-test-密钥-123"
        let sealed = SecretVault.seal(plain)
        WBHarness.eq("seal 带 enc:v1: 前缀", sealed.hasPrefix(SecretVault.prefix), true)
        WBHarness.eq("seal 不再等于明文", sealed == plain, false)
        WBHarness.eq("open(seal(x)) == x", SecretVault.open(sealed), plain)
        WBHarness.eq("重复 seal 不二次加密", SecretVault.seal(sealed), sealed)
        WBHarness.eq("open 老明文原样返回", SecretVault.open("plain-password"), "plain-password")
        WBHarness.eq("open 空串原样返回", SecretVault.open(""), "")

        // 篡改 / 截断 / 非法 base64：GCM 校验失败必须返回空串，不能返回疑似明文
        var body = Array(String(sealed.dropFirst(SecretVault.prefix.count)))
        let mid = body.count / 2
        body[mid] = body[mid] == "A" ? "B" : "A"
        WBHarness.eq("篡改密文返回空串", SecretVault.open(SecretVault.prefix + String(body)), "")
        WBHarness.eq("截断密文返回空串",
                     SecretVault.open(String(sealed.prefix(SecretVault.prefix.count + 8))), "")
        WBHarness.eq("非法 base64 返回空串", SecretVault.open(SecretVault.prefix + "!!!not-base64!!!"), "")

        // 密钥文件必须落在隔离目录且权限 0600
        let attrs = try? FileManager.default.attributesOfItem(atPath: keyPath)
        let perms = ((attrs?[.posixPermissions] as? NSNumber)?.intValue ?? -1) & 0o777
        WBHarness.eq("vault.key 已写入隔离目录", FileManager.default.fileExists(atPath: keyPath), true)
        WBHarness.eq("vault.key 权限 0600", perms, 0o600)
    }

    // MARK: 2. MailMime
    static func mailMimeTests() {
        WBHarness.group("MailMime（RFC2047 / base64 / QP / GBK / multipart / HTML→文本）")

        // RFC 2047
        WBHarness.eq("RFC2047 B(UTF-8)", MailMime.decodeHeader("=?UTF-8?B?5Li76aKY57yW56CB5rWL6K+V?="), "主题编码测试")
        WBHarness.eq("RFC2047 Q(UTF-8)", MailMime.decodeHeader("=?UTF-8?Q?=E4=B8=AD=E6=96=87?="), "中文")
        WBHarness.eq("RFC2047 Q(GBK)", MailMime.decodeHeader("=?GBK?Q?=B2=E2=CA=D4?="), "测试")
        WBHarness.eq("RFC2047 混合普通文本 + 编码字",
                     MailMime.decodeHeader("Re: =?UTF-8?B?5rWL6K+V?="), "Re: 测试")
        WBHarness.eq("非编码头原样返回", MailMime.decodeHeader("hello world"), "hello world")

        // base64 / quoted-printable
        let b64 = MailMime.decodeTransfer(Data("aGVs\nbG8=".utf8), encoding: "base64")
        WBHarness.eq("base64 忽略换行", String(decoding: b64, as: UTF8.self), "hello")
        let qp = MailMime.decodeQP(Data("a=3Db=0A=E4=BD=A0".utf8))
        WBHarness.eq("QP 十六进制解码", [UInt8](qp), [0x61, 0x3D, 0x62, 0x0A, 0xE4, 0xBD, 0xA0])
        let qpSoft = MailMime.decodeQP(Data("abc=\r\ndef".utf8))
        WBHarness.eq("QP 软换行（=CRLF）", String(decoding: qpSoft, as: UTF8.self), "abcdef")

        // 字符集
        WBHarness.eq("GBK 解码", MailMime.decodeData(Data([0xD6, 0xD0, 0xCE, 0xC4]), charset: "GBK"), "中文")
        WBHarness.eq("GB18030 解码", MailMime.decodeData(Data([0xD6, 0xD0, 0xCE, 0xC4]), charset: "gb18030"), "中文")
        WBHarness.eq("UTF-8 解码", MailMime.decodeData(Data("你好".utf8), charset: "UTF-8"), "你好")
        WBHarness.eq("ISO-8859-1 解码", MailMime.decodeData(Data([0xE9]), charset: "iso-8859-1"), "é")

        // 头/体拆分 + 折行
        let (h, b) = MailMime.splitHeadersBody(Data("A: 1\r\n\r\nbody".utf8))
        WBHarness.eq("splitHeadersBody 头", h, "A: 1")
        WBHarness.eq("splitHeadersBody 体", String(decoding: b, as: UTF8.self), "body")
        let folded = MailMime.headers("Subject: a\n b\nX-Test: 1\n")
        WBHarness.eq("headers 续行展开", folded["subject"], "a b")
        WBHarness.eq("headers 小写键", folded["x-test"], "1")

        // 参数 / 地址
        WBHarness.eq("param 取带引号 boundary",
                     MailMime.param("multipart/alternative; boundary=\"B0UND\"", "boundary"), "B0UND")
        WBHarness.eq("param 取裸 charset", MailMime.param("text/plain; charset=GBK", "charset"), "GBK")
        WBHarness.eq("param 缺失返回 nil", MailMime.param("text/plain", "boundary"), nil)
        let addr = MailMime.parseAddress("腾讯云服务 <noreply@tencent.com>")
        WBHarness.eq("parseAddress 显示名", addr.name, "腾讯云服务")
        WBHarness.eq("parseAddress 地址", addr.addr, "noreply@tencent.com")
        let bare = MailMime.parseAddress("a@b.c")
        WBHarness.eq("parseAddress 裸地址", bare.addr, "a@b.c")

        // 日期：按本地时区格式化（测试里用同一套 DateFormatter 复算，避免依赖 runner 时区）
        let dateRaw = "Wed, 28 Oct 2026 09:12:00 +0800"
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        if let d = df.date(from: dateRaw) {
            WBHarness.eq("parseDate 转换到本地时区", MailMime.parseDate(dateRaw), DateUtil.fmt.string(from: d))
        } else {
            WBHarness.check("parseDate 测试夹具可解析", false, dateRaw)
        }
        WBHarness.matches("parseDate 输出格式", MailMime.parseDate(dateRaw), "^\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}$")
        WBHarness.matches("parseDate 空串回退当前时间", MailMime.parseDate(""),
                          "^\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}$")

        // 整封邮件解析：base64 正文
        let mailB64 = """
        From: =?UTF-8?B?6IW+6K6v5LqR5pyN5Yqh?= <noreply@tencent.com>
        To: boss@qq.com
        Subject: =?UTF-8?B?5Li76aKY57yW56CB5rWL6K+V?=
        Date: Wed, 28 Oct 2026 09:12:00 +0800
        Content-Type: text/plain; charset=UTF-8
        Content-Transfer-Encoding: base64

        \(MailMime.decodeData(Data("你好世界".utf8), charset: "utf-8").data(using: .utf8)!.base64EncodedString())
        """
        let p1 = MailMime.parse(Data(mailB64.utf8))
        WBHarness.eq("整封解析 主题（RFC2047）", p1.subject, "主题编码测试")
        WBHarness.eq("整封解析 发件人显示名", p1.fromName, "腾讯云服务")
        WBHarness.eq("整封解析 发件地址", p1.fromAddr, "noreply@tencent.com")
        WBHarness.eq("整封解析 base64 正文", p1.body, "你好世界")

        // 整封邮件解析：quoted-printable + 软换行
        let mailQP = """
        From: qp@example.com
        Subject: QP 测试
        Date: Wed, 28 Oct 2026 07:20:00 +0800
        Content-Type: text/plain; charset=UTF-8
        Content-Transfer-Encoding: quoted-printable

        =E4=BD=A0=E5=A5=BD=EF=BC=8C=E4=B8=96=
        =E7=95=8C
        """
        WBHarness.eq("整封解析 QP 正文", MailMime.parse(Data(mailQP.utf8)).body, "你好，世界")

        // multipart/alternative：plain + html 都要，正文优先 plain
        let multipart = """
        From: m@example.com
        Subject: 多部分邮件
        Date: Wed, 28 Oct 2026 07:20:00 +0800
        Content-Type: multipart/alternative; boundary="B0UND"

        --B0UND
        Content-Type: text/plain; charset=UTF-8

        纯文本正文
        --B0UND
        Content-Type: text/html; charset=UTF-8

        <p>HTML 正文</p>
        --B0UND--
        """
        let p2 = MailMime.parse(Data(multipart.utf8))
        WBHarness.eq("multipart 取 plain 正文", p2.body, "纯文本正文")
        WBHarness.contains("multipart 保留 htmlBody", p2.htmlBody, "<p>HTML 正文</p>")

        // multipart + GBK + base64
        let gbkPart = """
        Content-Type: multipart/mixed; boundary="GB"

        --GB
        Content-Type: text/plain; charset=GBK
        Content-Transfer-Encoding: base64

        1tDOxA==
        --GB--
        """
        let p3 = MailMime.parse(Data(gbkPart.utf8))
        WBHarness.eq("multipart GBK base64 正文", p3.body, "中文")

        // 只有 HTML 时降级成纯文本
        let htmlOnly = """
        From: h@example.com
        Subject: 只有 HTML
        Content-Type: text/html; charset=UTF-8

        <p>第一段</p><p>第二段</p>
        """
        WBHarness.eq("只有 HTML 时降级为纯文本", MailMime.parse(Data(htmlOnly.utf8)).body, "第一段\n\n第二段")

        // 空主题 / 空正文兜底
        let emptyMail = MailMime.parse(Data("Subject: \nContent-Type: text/plain\n\n".utf8))
        WBHarness.eq("空主题兜底", emptyMail.subject, "（无主题）")
        WBHarness.eq("空正文兜底", emptyMail.body, "（无正文）")

        // HTML → 纯文本
        let html = "<style>p{color:red}</style><p>你好&nbsp;世界</p><br>第二行 &amp; &lt;结束&gt;"
        WBHarness.eq("htmlToText 去标签/实体/换行",
                     MailMime.htmlToText(html), "你好 世界\n\n第二行 & <结束>")
    }

    // MARK: 3. GitService.parseDiff
    static func parseDiffTests() {
        WBHarness.group("GitService.parseDiff（unified diff 增删行统计）")
        let diff = [
            "diff --git a/src/A.swift b/src/A.swift",
            "index 1111111..2222222 100644",
            "--- a/src/A.swift",
            "+++ b/src/A.swift",
            "@@ -1,3 +1,3 @@",
            "+added line",
            "-removed line",
            " context",
            "diff --git a/new.txt b/new.txt",
            "new file mode 100644",
            "index 0000000..3333333",
            "--- /dev/null",
            "+++ b/new.txt",
            "@@ -0,0 +1,2 @@",
            "+hello",
            "+world",
            "diff --git a/assets/logo.png b/assets/logo.png",
            "Binary files a/assets/logo.png and b/assets/logo.png differ"
        ].joined(separator: "\n")

        let stats = GitService.parseDiff(diff)
        WBHarness.eq("文件数", stats.count, 3)
        if stats.count == 3 {
            WBHarness.eq("文件 1 路径", stats[0].file, "src/A.swift")
            WBHarness.eq("文件 1 增行", stats[0].added, 1)
            WBHarness.eq("文件 1 删行", stats[0].removed, 1)
            WBHarness.eq("文件 2 路径", stats[1].file, "new.txt")
            WBHarness.eq("文件 2 增行", stats[1].added, 2)
            WBHarness.eq("文件 2 删行", stats[1].removed, 0)
            WBHarness.eq("Binary 文件计入但无行数", stats[2].added + stats[2].removed, 0)
        }
        WBHarness.eq("空 diff 返回空数组", GitService.parseDiff("").count, 0)
        let odd = GitService.parseDiff("diff --git weird\n+one")
        WBHarness.eq("无 b/ 前缀时文件名 unknown", odd.first?.file ?? "", "unknown")
        WBHarness.eq("无 b/ 前缀时仍统计增行", odd.first?.added ?? -1, 1)
        // +++/--- 头行不能被算成增删
        let headersOnly = GitService.parseDiff("diff --git a/x b/x\n--- a/x\n+++ b/x\n")
        WBHarness.eq("---/+++ 头行不计入行数",
                     (headersOnly.first?.added ?? -1) + (headersOnly.first?.removed ?? -1), 0)
    }

    // MARK: 3b. 本机 Git（porcelain / log 解析 / 提交信息清理）
    static func localGitTests() {
        WBHarness.group("LocalGitService.parsePorcelain（-z 状态解析）")
        let raw = " M a.txt\u{0}?? b.txt\u{0}R  new.txt\u{0}old.txt\u{0}UU conflict.txt\u{0}"
        let changes = LocalGitService.parsePorcelain(raw)
        WBHarness.eq("条目数", changes.count, 4)
        if changes.count == 4 {
            WBHarness.eq("未暂存路径", changes[0].path, "a.txt")
            WBHarness.eq("未暂存不是 staged", changes[0].isStaged, false)
            WBHarness.eq("未暂存有工作区改动", changes[0].hasWorktreeChange, true)
            WBHarness.eq("未暂存类型", changes[0].kindLabel, "修改")
            WBHarness.eq("未跟踪标记", changes[1].isUntracked, true)
            WBHarness.eq("未跟踪类型", changes[1].kindLabel, "新增")
            WBHarness.eq("重命名保留新路径", changes[2].path, "new.txt")
            WBHarness.eq("重命名保留旧路径", changes[2].originalPath, "old.txt")
            WBHarness.eq("重命名展示", changes[2].displayName, "old.txt → new.txt")
            WBHarness.eq("重命名提交带旧路径", changes[2].pathspec, ["new.txt", "old.txt"])
            WBHarness.eq("冲突识别", changes[3].isConflicted, true)
            WBHarness.eq("冲突类型", changes[3].kindLabel, "冲突")
        }
        let cjk = LocalGitService.parsePorcelain("?? 文件 名.txt\u{0}")
        WBHarness.eq("中文与空格路径", cjk.first?.path ?? "", "文件 名.txt")
        WBHarness.eq("空输入返回空", LocalGitService.parsePorcelain("").count, 0)
        WBHarness.eq("损坏条目被跳过", LocalGitService.parsePorcelain("XX\u{0}").count, 0)

        WBHarness.group("LocalGitService.parseLog（\\u{1f} / \\u{1e} 分隔）")
        let logRaw = "abc123\u{1f}abc1234\u{1f}张三\u{1f}2026-12-03T09:31:59+08:00\u{1f}fix: 修复登录\u{1e}"
        let commits = LocalGitService.parseLog(logRaw)
        WBHarness.eq("提交数", commits.count, 1)
        WBHarness.eq("提交说明", commits.first?.message ?? "", "fix: 修复登录")
        WBHarness.eq("提交作者", commits.first?.author ?? "", "张三")
        WBHarness.eq("时间转本地串", DateUtil.localFromISO("2026-12-03T09:31:59+08:00").hasPrefix("2026-12-03"), true)
        WBHarness.eq("空 log 返回空", LocalGitService.parseLog("").count, 0)

        WBHarness.group("CommitMessageAI.clean（去代码块 / 前缀 / 多余空行）")
        WBHarness.eq("去围栏", CommitMessageAI.clean("```\nfeat: 新增导出\n\n- 支持 CSV\n```"),
                     "feat: 新增导出\n\n- 支持 CSV")
        WBHarness.eq("去前缀", CommitMessageAI.clean("提交信息：fix: 修正空指针"), "fix: 修正空指针")
        WBHarness.eq("压多余空行", CommitMessageAI.clean("a\n\n\n\nb"), "a\n\nb")
        WBHarness.eq("空输入", CommitMessageAI.clean("   "), "")
    }

    // MARK: 4. DateUtil
    static func dateUtilTests() {
        WBHarness.group("DateUtil（日期格式化 / 相对时间 / 偏移）")
        WBHarness.matches("today 格式", DateUtil.today(), "^\\d{4}-\\d{2}-\\d{2}$")
        WBHarness.matches("now 格式", DateUtil.now(), "^\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}$")

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        WBHarness.eq("day(0) == 今天", DateUtil.day(offset: 0), fmt.string(from: today))
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: today),
           let plus7 = cal.date(byAdding: .day, value: 7, to: today) {
            WBHarness.eq("day(1) == 明天", DateUtil.day(offset: 1), fmt.string(from: tomorrow))
            WBHarness.eq("day(7) == 7 天后", DateUtil.day(offset: 7), fmt.string(from: plus7))
        }
        WBHarness.check("parse(yyyy-MM-dd) 可解析", DateUtil.parse("2026-10-30") != nil)
        WBHarness.check("parse(yyyy-MM-dd HH:mm) 可解析", DateUtil.parse("2026-10-30 09:12") != nil)
        WBHarness.check("parse(非法) 返回 nil", DateUtil.parse("明年这时候") == nil)

        // relative 的口径：无法解析时原样返回；3 小时前 → "N 小时前"
        WBHarness.eq("relative 无法解析原样返回", DateUtil.relative("不是日期"), "不是日期")
        let threeHoursAgo = DateUtil.fmt.string(from: Date().addingTimeInterval(-(3 * 3600 + 120)))
        WBHarness.contains("relative 3 小时前", DateUtil.relative(threeHoursAgo), "小时前")
        WBHarness.eq("fmt 与 parse 往返", DateUtil.fmt.string(from: DateUtil.parse("2026-10-30 09:12")!),
                     "2026-10-30 09:12")
    }

    // MARK: 5. TaskStatus
    static func taskStatusTests() {
        WBHarness.group("TaskStatus（任务状态口径）")
        WBHarness.eq("全部状态数", TaskStatus.all.count, 6)
        WBHarness.eq("在办状态数", TaskStatus.open.count, 4)
        WBHarness.eq("全部状态顺序",
                     TaskStatus.all, ["待办", "进行中", "待评审", "延后处理", "已完成", "废弃任务"])
        WBHarness.eq("在办状态顺序", TaskStatus.open, ["待办", "进行中", "待评审", "延后处理"])
        WBHarness.eq("在办 ⊂ 全部", TaskStatus.open.allSatisfy { TaskStatus.all.contains($0) }, true)
        WBHarness.eq("已完成不算在办", TaskStatus.open.contains("已完成"), false)
        WBHarness.eq("废弃任务不算在办", TaskStatus.open.contains("废弃任务"), false)
        WBHarness.eq("状态无重复", Set(TaskStatus.all).count, TaskStatus.all.count)
        WBHarness.eq("新建任务默认状态合法", TaskStatus.all.contains(TaskItem().status), true)
        WBHarness.eq("新建任务默认在办", TaskStatus.open.contains(TaskItem().status), true)
    }

    // MARK: 6. Markdown 块解析
    static func blockDesc(_ b: MDBlock) -> String {
        switch b {
        case .heading(let level, let text): return "h\(level):\(text)"
        case .paragraph(let text): return "p:\(text)"
        case .code(let lang, let content): return "code:\(lang):\(content)"
        case .bullet(let items, let ordered): return "list:\(ordered):\(items.joined(separator: "/"))"
        case .table(let header, let rows):
            let r = rows.map { $0.joined(separator: "/") }.joined(separator: ";")
            return "table:\(header.joined(separator: "/")):\(r)"
        case .quote(let text): return "quote:\(text)"
        case .divider: return "divider"
        }
    }

    static func markdownTests() {
        WBHarness.group("MDParser（Markdown 块解析）")
        WBHarness.eq("空文本 0 块", MDParser.parse("").count, 0)

        let heading = MDParser.parse("# 标题一\n### 三级标题")
        WBHarness.eq("标题块数", heading.count, 2)
        if heading.count == 2 {
            WBHarness.eq("H1", blockDesc(heading[0]), "h1:标题一")
            WBHarness.eq("H3", blockDesc(heading[1]), "h3:三级标题")
        }
        WBHarness.eq("# 后无空格按段落处理", blockDesc(MDParser.parse("#no-space")[0]), "p:#no-space")

        let code = MDParser.parse("```swift\nlet x = 1\nprint(x)\n```")
        WBHarness.eq("代码块语言", blockDesc(code[0]), "code:swift:let x = 1\nprint(x)")

        let md = [
            "# 标题一",
            "正文第一段。",
            "",
            "- 列表 A",
            "- 列表 B",
            "",
            "1. 第一",
            "2. 第二",
            "",
            "```swift",
            "let x = 1",
            "```",
            "",
            "> 引用内容",
            "",
            "| 名称 | 值 |",
            "| --- | --- |",
            "| a | 1 |",
            "",
            "---",
            "结尾段落"
        ].joined(separator: "\n")

        let blocks = MDParser.parse(md)
        let expect = [
            "h1:标题一",
            "p:正文第一段。",
            "list:false:列表 A/列表 B",
            "list:true:第一/第二",
            "code:swift:let x = 1",
            "quote:引用内容",
            "table:名称/值:a/1",
            "divider",
            "p:结尾段落"
        ]
        WBHarness.eq("混合文档块数", blocks.count, expect.count)
        WBHarness.eq("混合文档块顺序", blocks.map(blockDesc), expect)
        WBHarness.eq("块 key 唯一", Set(blocks.map(\.key)).count, blocks.count)

        let multiLinePara = MDParser.parse("第一行\n第二行")
        WBHarness.eq("段落多行合并", blockDesc(multiLinePara[0]), "p:第一行\n第二行")

        let bullets = MDParser.parse("- a\n- b\n* c")
        WBHarness.eq("连续列表合并为一块", bullets.count, 1)
        WBHarness.eq("无序列表项", blockDesc(bullets[0]), "list:false:a/b/c")

        let quote = MDParser.parse("> 引用一\n> 引用二")
        WBHarness.eq("连续引用合并", blockDesc(quote[0]), "quote:引用一 引用二")

        let table = MDParser.parse("| A | B |\n| --- | --- |\n| 1 | 2 |\n| 3 | 4 |")
        WBHarness.eq("表格表头+两行", blockDesc(table[0]), "table:A/B:1/2;3/4")

        let divider = MDParser.parse("段落\n\n---")
        WBHarness.eq("分割线单独成块", divider.map(blockDesc), ["p:段落", "divider"])
        WBHarness.eq("首块不产生分割线", MDParser.parse("---").count, 0)

        WBHarness.group("MDParser.compact（卡片 / 单行摘要）")
        WBHarness.eq("纯文本原样", MDParser.compact("普通一句话"), "普通一句话")
        WBHarness.eq("标题与列表去符号", MDParser.compact("# 标题\n- 甲\n- 乙"), "标题 · 甲 · 乙")
        WBHarness.eq("段落内换行压平", MDParser.compact("第一行\n第二行"), "第一行 第二行")
        WBHarness.eq("多段落用分隔符", MDParser.compact("段落一\n\n段落二"), "段落一 · 段落二")
        WBHarness.eq("代码块只取首行", MDParser.compact("```swift\nlet x = 1\nprint(x)\n```"), "let x = 1")
        WBHarness.eq("表格取表头", MDParser.compact("| 端 | 状态 |\n| --- | --- |\n| Mac | 完成 |"), "端 / 状态")
        WBHarness.eq("分割线不产生分隔符", MDParser.compact("甲\n\n---\n\n乙"), "甲 · 乙")
    }

    // MARK: 7. FeishuRichCard（markdown 表格 → 飞书卡片原生 table 组件）
    //
    // 线上 bug：飞书的 markdown 组件不支持表格，AI 回复里的表格直接显示成裸竖线。
    // 这里只测纯转换逻辑（不联网）：分段、列/行解析、单元格清洗、超限降级。
    static func tableElement(_ els: [[String: Any]]) -> [String: Any]? {
        els.first { ($0["tag"] as? String) == "table" }
    }

    static func feishuCardTests() {
        WBHarness.group("FeishuRichCard（markdown 表格 → 卡片 table 组件）")
        let sample = """
        **巡检结果**
        | 指标 | 78 (10.168.1.78) | 77 | 评价 |
        |:---|:---:|---:|---|
        | 连通性 | **成功** | 成功 | 都正常 |
        | 根分区 `/` | 8.4G / 50G (18%) | 11G / 50G (24%) | 健康 |
        以上。
        """
        WBHarness.eq("识别含表格", FeishuRichCard.containsTable(sample), true)
        WBHarness.eq("纯文本不含表格", FeishuRichCard.containsTable("只有文字，没有表格"), false)

        let els = FeishuRichCard.elements(fromMarkdown: sample)
        WBHarness.eq("文本+表格+文本共 3 个元素", els.count, 3)
        WBHarness.eq("中间元素是 table", els.count > 1 ? (els[1]["tag"] as? String ?? "") : "", "table")
        if let table = tableElement(els) {
            let columns = table["columns"] as? [[String: Any]] ?? []
            let rows = table["rows"] as? [[String: Any]] ?? []
            WBHarness.eq("列数", columns.count, 4)
            WBHarness.eq("第 2 列表头", columns.count > 1 ? (columns[1]["display_name"] as? String ?? "") : "", "78 (10.168.1.78)")
            WBHarness.eq("表头不带 markdown 标记", columns.first?["display_name"] as? String ?? "", "指标")
            WBHarness.eq("数据行数", rows.count, 2)
            WBHarness.eq("单元格去加粗", rows.first?["c1"] as? String ?? "", "成功")
            WBHarness.eq("单元格去反引号", rows.count > 1 ? (rows[1]["c0"] as? String ?? "") : "", "根分区 /")
            WBHarness.eq("冒号对齐 left", columns.first?["horizontal_align"] as? String ?? "", "left")
            WBHarness.eq("冒号对齐 center", columns.count > 1 ? (columns[1]["horizontal_align"] as? String ?? "") : "", "center")
            WBHarness.eq("冒号对齐 right", columns.count > 2 ? (columns[2]["horizontal_align"] as? String ?? "") : "", "right")
            WBHarness.eq("未标注默认 left", columns.count > 3 ? (columns[3]["horizontal_align"] as? String ?? "") : "", "left")
            WBHarness.eq("分页大小不超过行数", table["page_size"] as? Int ?? 0, 2)
        }

        // 晨报/收工：markdown 标题 + 列表 + 表格必须统一进卡片渲染，不能露出 ## / | 原始语法
        let report = """
        # 晨报·2026-11-02

        ## 1. 今日重点
        1. **排查 77** SSH 超时
        2. 复核 `fmtFen` 修复

        ## 2. 代码与服务器
        | 主机 | 状态 |
        |---|---|
        | 78 | 正常 |
        """
        let reportEls = FeishuRichCard.elements(fromMarkdown: report)
        let textContents = reportEls.compactMap { $0["content"] as? String }.joined(separator: "\n")
        WBHarness.notContains("卡片文本不露标题井号", textContents, "## ")
        WBHarness.notContains("卡片文本不露裸管道表格", textContents, "| 主机 |")
        WBHarness.contains("标题转加粗", textContents, "**晨报·2026-11-02**")
        WBHarness.contains("行内加粗保留", textContents, "**排查 77**")
        WBHarness.eq("报告表格成为 table 组件", tableElement(reportEls) != nil, true)

        // 只有表头 + 分隔行（没有数据）：退回条目式文本，不生成空表格
        let headerOnly = "| A | B |\n|---|---|"
        let headerOnlyEls = FeishuRichCard.elements(fromMarkdown: headerOnly)
        WBHarness.eq("空表不生成 table", tableElement(headerOnlyEls) == nil, true)

        // 无表头（没有分隔行）：整块当数据，表头留空
        let noHeader = "| 1 | 2 |\n| 3 | 4 |"
        if let t = tableElement(FeishuRichCard.elements(fromMarkdown: noHeader)) {
            let cols = t["columns"] as? [[String: Any]] ?? []
            WBHarness.eq("无表头时表头留空", cols.first?["display_name"] as? String ?? "x", "")
            WBHarness.eq("无表头时 2 行数据", (t["rows"] as? [[String: Any]] ?? []).count, 2)
        } else {
            WBHarness.check("无表头时仍解析出表格", false)
        }

        // 转义竖线：\| 属于单元格内容，不参与切分
        WBHarness.eq("转义竖线", FeishuRichCard.splitCells("| a \\| b | c |"), ["a | b", "c"])

        // 飞书限制单卡最多 5 个表格：第 6 个降级为条目文本，不丢内容
        let sixTables = (1...6).map { "| 列\($0) | 值 |\n|---|---|\n| a | b |" }.joined(separator: "\n\n")
        let sixEls = FeishuRichCard.elements(fromMarkdown: sixTables)
        let tableCnt = sixEls.filter { ($0["tag"] as? String) == "table" }.count
        WBHarness.eq("最多 5 个 table 元素", tableCnt, 5)
        let dumped = sixEls.map { ($0["content"] as? String) ?? "" }.joined()
        WBHarness.contains("第 6 个表格降级为文本", dumped, "列6")

        // 卡片整体 JSON
        let card = FeishuRichCard.card(fromMarkdown: sample)
        WBHarness.eq("卡片 elements 数", (card["elements"] as? [[String: Any]] ?? []).count, 3)
        WBHarness.eq("卡片 config 存在", card["config"] as? [String: Any] != nil, true)

        // 无表格 → 单个 markdown 元素
        let plain = FeishuRichCard.elements(fromMarkdown: "# 标题\n正文")
        WBHarness.eq("无表格只有 1 个元素", plain.count, 1)
        WBHarness.eq("无表格走 markdown 组件", plain.first?["tag"] as? String ?? "", "markdown")
        WBHarness.contains("标题转加粗", plain.first?["content"] as? String ?? "", "**标题**")
    }

    // MARK: 8. 总管事会话来源 / 提示词一致性
    //
    // 这两条是线上踩过的坑的护栏：
    //   · 飞书会话以前没有来源标记，侧栏里和本地会话长得一样，用户以为飞书对话没记录；
    //   · 系统提示词里 run_skill 曾被写了两遍（一份精简一份详细），模型两处都读到会摇摆。
    static func chatChannelTests() {
        WBHarness.group("ChatSession 来源渠道（侧栏徽标）")
        WBHarness.eq("本地会话无渠道标记", ChatSession(title: "新的对话").channelLabel, nil)
        WBHarness.eq("飞书会话显示「飞书」", ChatSession(title: "飞书会话", source: "feishu").channelLabel, "飞书")
        WBHarness.eq("空来源按本地处理", ChatSession(title: "x", source: "").channelLabel, nil)

        WBHarness.group("ChiefContext.defaultPrompt（机制提示词）")
        let prompt = ChiefContext.defaultPrompt
        let runSkillBullets = prompt.components(separatedBy: "- run_skill：").count - 1
        WBHarness.eq("run_skill 说明不重复", runSkillBullets, 1)
        WBHarness.contains("人设优先级写清楚", prompt, "人格设定（SOUL）")
        WBHarness.contains("技能块格式存在", prompt, "workbench-skill")
        WBHarness.contains("动作块格式存在", prompt, "workbench-action")

        WBHarness.group("StewardMemories.pick（按问题检索，不再全量灌 40 条）")
        let mail = StewardMemory(id: 1, kind: "fact", content: "邮箱 xcy@xcy.club 用阿里企业邮 IMAP 993", source: "manual", createdAt: "2026-11-01 10:00")
        let ops = StewardMemory(id: 2, kind: "pref", content: "巡检报告按结论-指标-风险-建议四段输出", source: "manual", createdAt: "2026-11-02 09:00")
        let task = StewardMemory(id: 3, kind: "decision", content: "建任务默认优先级为中", source: "auto", createdAt: "2026-11-02 09:30")
        let pool = [mail, ops, task]
        WBHarness.eq("空 query 退回最近三条", StewardMemories.pick(pool, query: "").map(\.id), [3, 2, 1])
        WBHarness.eq("limit 生效", StewardMemories.pick(pool, query: "", limit: 2).count, 2)
        WBHarness.check("问邮箱命中邮箱记忆", StewardMemories.pick(pool, query: "邮箱收不到信了").map(\.id).contains(1))
        WBHarness.check("问巡检命中巡检记忆", StewardMemories.pick(pool, query: "帮我看下服务器巡检").map(\.id).contains(2))

        WBHarness.group("ChiefTurn 渠道标识")
        WBHarness.eq("飞书渠道值", ChiefTurn.Channel.feishu.rawValue, "feishu")
        WBHarness.contains("飞书留痕名字带渠道", ChiefTurn.Channel.feishu.agentLabel, "飞书")
        WBHarness.eq("本地渠道留痕名字", ChiefTurn.Channel.local.agentLabel, "总管事")
    }

    // MARK: 10. 技能文件解析（hermes SKILL.md 兼容）
    //
    // 目标：hermes 官方格式（skills/<分类>/<技能>/SKILL.md，带 version/author/metadata 等键）
    // 与社区常见写法（引号、块标量、allowed-tools）都能被正确认出来，
    // 不然「拷进 skills/ 就能用」是句空话。
    static func skillFileTests() {
        WBHarness.group("StewardWorkspace.parseSkill（hermes SKILL.md 兼容）")
        let hermes = """
        ---
        name: arxiv-search
        description: Search arXiv papers
        version: 1.0.0
        author: Someone
        license: MIT
        platforms: [macos, linux]
        metadata:
          hermes:
            tags: [Research]
        ---

        # arXiv 论文检索

        ## When to Use
        用户让你查论文、找相关工作的时候。

        ## Procedure
        1. 检索
        2. 汇总
        """
        if let s = StewardWorkspace.parseSkill(hermes, fallbackName: "arxiv-demo") {
            WBHarness.eq("hermes 名称（kebab → 空格）", s.name, "arxiv search")
            WBHarness.eq("hermes description", s.summary, "Search arXiv papers")
            WBHarness.contains("场景从 When to Use 段兜底", s.whenToUse, "查论文")
            WBHarness.contains("正文完整保留", s.steps, "## Procedure")
            WBHarness.eq("hermes 自带工具名不映射成本机动作", s.tools, "")
        } else {
            WBHarness.check("hermes SKILL.md 能解析", false)
        }

        let quoted = """
        ---
        name: "Foo Helper"
        description: >-
          一段很长的说明
          折成两行写。
        allowed-tools: Bash, Read
        ---

        # Foo Helper
        正文。
        """
        if let s = StewardWorkspace.parseSkill(quoted, fallbackName: "foo") {
            WBHarness.eq("引号名称去掉引号", s.name, "Foo Helper")
            WBHarness.eq("块标量 description 折成一行", s.summary, "一段很长的说明 折成两行写。")
            WBHarness.eq("allowed-tools 被识别", s.tools, "Bash, Read")
        } else {
            WBHarness.check("引号/块标量技能能解析", false)
        }

        let fallback = """
        ---
        description: 没有 name 的社区技能
        ---

        # 排版助手

        ## When to Use
        要排版的时候。
        """
        if let s = StewardWorkspace.parseSkill(fallback, fallbackName: "skill") {
            WBHarness.eq("没有 name 用正文 H1", s.name, "排版助手")
        } else {
            WBHarness.check("无 name 技能能解析", false)
        }

        let plain = "只有正文、没有 frontmatter 的技能步骤。"
        if let s = StewardWorkspace.parseSkill(plain, fallbackName: "my-skill") {
            WBHarness.eq("无 frontmatter 用文件名兜底", s.name, "my skill")
        } else {
            WBHarness.check("无 frontmatter 也能解析", false)
        }

        WBHarness.eq("SKILL.md 用所在目录名兜底",
                     StewardWorkspace.fallbackName(for: URL(fileURLWithPath: "/tmp/x/arxiv/SKILL.md")), "arxiv")
        WBHarness.eq("平铺 .md 用文件名兜底",
                     StewardWorkspace.fallbackName(for: URL(fileURLWithPath: "/tmp/x/legacy.md")), "legacy")
    }

    // MARK: 11. 本机能力动作目录（终端 / Python / 文件 / 网页）
    //
    // 只测纯逻辑：hermes/Claude 工具名映射、自动 vs 确认分级、技能授权过滤。
    // 真正执行命令/文件的链路在 tests/run-tests.sh 的 --local-exec-smoke 里跑（临时目录 + 隔离 HOME）。
    static func localToolsTests() {
        WBHarness.group("StewardTools 本机动作（hermes 工具名映射 / 分级）")
        WBHarness.eq("Bash → 跑命令", StewardTools.canonicalKind("Bash"), "run_command")
        WBHarness.eq("terminal → 跑命令", StewardTools.canonicalKind("terminal"), "run_command")
        WBHarness.eq("Read → 读文件", StewardTools.canonicalKind("Read"), "read_file")
        WBHarness.eq("Write → 写文件", StewardTools.canonicalKind("write"), "write_file")
        WBHarness.eq("WebFetch → 抓网页", StewardTools.canonicalKind("WebFetch"), "fetch_url")
        WBHarness.eq("LS → 列目录", StewardTools.canonicalKind("LS"), "list_dir")
        WBHarness.eq("未知工具原样保留", StewardTools.canonicalKind("my_custom_tool"), "my_custom_tool")

        let localKinds = Set(StewardTools.localKinds)
        WBHarness.eq("本机动作共 6 个", localKinds.count, 6)
        for k in ["read_file", "list_dir", "fetch_url", "run_command", "run_python", "write_file"] {
            WBHarness.eq("isLocal(\(k))", StewardTools.isLocal(k), true)
        }
        WBHarness.eq("isLocal(create_task) 为假", StewardTools.isLocal("create_task"), false)

        WBHarness.eq("读文件自动执行", StewardTools.isAuto("read_file"), true)
        WBHarness.eq("列目录自动执行", StewardTools.isAuto("list_dir"), true)
        WBHarness.eq("抓网页需要确认（防自动外传数据）", StewardTools.isAuto("fetch_url"), false)
        WBHarness.eq("跑命令必须确认", StewardTools.isAuto("run_command"), false)
        WBHarness.eq("跑 Python 必须确认", StewardTools.isAuto("run_python"), false)
        WBHarness.eq("写文件必须确认", StewardTools.isAuto("write_file"), false)

        let confirmNames = Set(StewardTools.confirmLocalToolDefs.map(\.name))
        WBHarness.eq("确认类本机工具 4 个", confirmNames.count, 4)
        WBHarness.check("确认类包含 run_command", confirmNames.contains("run_command"))
        WBHarness.check("确认类不含 read_file", !confirmNames.contains("read_file"))

        WBHarness.group("技能本机授权（默认碰不到本机动作）")
        var s = StewardSkill()
        s.name = "测试技能"
        s.tools = "Bash, sync_mail"
        s.allowLocal = 0
        WBHarness.eq("未授权：只留下只读动作", StewardTools.knownTools(s), ["sync_mail"])
        s.allowLocal = 1
        let allowed = StewardTools.knownTools(s)
        WBHarness.check("已授权：Bash 映射成 run_command", allowed.contains("run_command"))
        WBHarness.check("已授权：只读动作仍在", allowed.contains("sync_mail"))

        WBHarness.group("LocalExecResult 文案")
        var r = LocalExecResult()
        r.ok = true
        r.output = "hello"
        WBHarness.eq("成功文本", r.text, "hello")
        r.output = ""
        WBHarness.contains("空输出兜底", r.text, "无输出")
        var f = LocalExecResult()
        f.error = "未开启"
        WBHarness.contains("错误优先展示", f.text, "未开启")
    }

    // MARK: 9. AutopilotPolicy / AutopilotItem（邮件值守纯逻辑）
    //
    // 只碰不依赖 DB / 网络的模型与策略：分级白名单、必填参数校验、payload/undo 编解码、
    // 状态语义。流水线本身（--autopilot-smoke）在 tests/run-tests.sh 里跑。
    static func autopilotTests() {
        WBHarness.group("AutopilotPolicy 分级（档位由策略硬编码，模型无权决定）")
        WBHarness.eq("自动档动作", AutopilotPolicy.autoKinds,
                     ["create_task", "append_task_detail", "save_mail_draft"])
        WBHarness.eq("确认档动作", AutopilotPolicy.confirmKinds,
                     ["update_task", "set_task_status", "create_meeting", "create_event", "schedule_set"])
        WBHarness.eq("全部动作 = 自动档 + 确认档", AutopilotPolicy.allKinds,
                     AutopilotPolicy.autoKinds + AutopilotPolicy.confirmKinds)
        WBHarness.eq("动作无重复", Set(AutopilotPolicy.allKinds).count, AutopilotPolicy.allKinds.count)

        for kind in ["create_task", "append_task_detail", "save_mail_draft"] {
            WBHarness.eq("\(kind) → auto", AutopilotPolicy.tier(for: kind), "auto")
        }
        for kind in ["update_task", "set_task_status", "create_meeting", "create_event", "schedule_set"] {
            WBHarness.eq("\(kind) → confirm", AutopilotPolicy.tier(for: kind), "confirm")
        }
        // 未知 / 空 / 大小写不同 / 带空格：一律 nil（不回退成自动档）
        WBHarness.eq("未知 kind → nil", AutopilotPolicy.tier(for: "delete_all_tasks"), nil)
        WBHarness.eq("空 kind → nil", AutopilotPolicy.tier(for: ""), nil)
        WBHarness.eq("大小写敏感", AutopilotPolicy.tier(for: "CREATE_TASK"), nil)
        WBHarness.eq("首尾空格不匹配", AutopilotPolicy.tier(for: " create_task"), nil)

        WBHarness.group("AutopilotPolicy isSupported / kindName")
        WBHarness.eq("isSupported 自动档", AutopilotPolicy.isSupported("save_mail_draft"), true)
        WBHarness.eq("isSupported 确认档", AutopilotPolicy.isSupported("create_meeting"), true)
        WBHarness.eq("isSupported 未知", AutopilotPolicy.isSupported("send_mail"), false)
        WBHarness.eq("isSupported 空", AutopilotPolicy.isSupported(""), false)
        WBHarness.eq("kindName create_task", AutopilotPolicy.kindName("create_task"), "建任务")
        WBHarness.eq("kindName append_task_detail", AutopilotPolicy.kindName("append_task_detail"), "补任务备注")
        WBHarness.eq("kindName save_mail_draft", AutopilotPolicy.kindName("save_mail_draft"), "存邮件草稿")
        WBHarness.eq("kindName update_task", AutopilotPolicy.kindName("update_task"), "改任务")
        WBHarness.eq("kindName set_task_status", AutopilotPolicy.kindName("set_task_status"), "改任务状态")
        WBHarness.eq("kindName create_meeting", AutopilotPolicy.kindName("create_meeting"), "建会议")
        WBHarness.eq("kindName create_event", AutopilotPolicy.kindName("create_event"), "加日程")
        WBHarness.eq("kindName schedule_set", AutopilotPolicy.kindName("schedule_set"), "改定时任务")
        WBHarness.eq("kindName 未知原样返回", AutopilotPolicy.kindName("whatever"), "whatever")
        let named = AutopilotPolicy.allKinds.allSatisfy { AutopilotPolicy.kindName($0) != $0 }
        WBHarness.eq("所有支持的动作都有中文名", named, true)

        WBHarness.group("AutopilotPolicy requiredArgs / validate")
        WBHarness.eq("create_task 必填 title", AutopilotPolicy.requiredArgs(for: "create_task"), ["title"])
        WBHarness.eq("append_task_detail 必填", AutopilotPolicy.requiredArgs(for: "append_task_detail"), ["task", "note"])
        WBHarness.eq("save_mail_draft 必填", AutopilotPolicy.requiredArgs(for: "save_mail_draft"), ["subject", "body"])
        WBHarness.eq("set_task_status 必填", AutopilotPolicy.requiredArgs(for: "set_task_status"), ["task", "status"])
        WBHarness.eq("create_meeting 必填", AutopilotPolicy.requiredArgs(for: "create_meeting"), ["title", "meetDate"])
        WBHarness.eq("create_event 必填", AutopilotPolicy.requiredArgs(for: "create_event"), ["title", "startAt"])
        WBHarness.eq("schedule_set 必填", AutopilotPolicy.requiredArgs(for: "schedule_set"), ["slug"])
        WBHarness.eq("未知 kind 无必填", AutopilotPolicy.requiredArgs(for: "nope"), [])

        WBHarness.eq("合法参数通过", AutopilotPolicy.validate(kind: "create_task", args: ["title": "跟进续费"]), nil)
        WBHarness.eq("缺参数返回原因", AutopilotPolicy.validate(kind: "create_task", args: [:]), "缺少参数 title")
        WBHarness.eq("参数为空白也算缺", AutopilotPolicy.validate(kind: "create_task", args: ["title": "   \n\t "]),
                     "缺少参数 title")
        WBHarness.eq("多必填只报第一个缺项",
                     AutopilotPolicy.validate(kind: "append_task_detail", args: ["task": "周报"]),
                     "缺少参数 note")
        WBHarness.eq("必填齐全通过（多给参数不影响）",
                     AutopilotPolicy.validate(kind: "append_task_detail",
                                              args: ["task": "周报", "note": "补充", "extra": "x"]), nil)
        WBHarness.eq("确认档缺参数同样拒绝",
                     AutopilotPolicy.validate(kind: "set_task_status", args: ["task": "周报"]), "缺少参数 status")
        WBHarness.eq("未知 kind 不在白名单",
                     AutopilotPolicy.validate(kind: "send_mail", args: ["title": "x"]),
                     "动作不在白名单：send_mail")

        WBHarness.group("AutopilotPolicy shouldSuppressConfirm（确认档抑制词）")
        WBHarness.eq("仅供参考抑制", AutopilotPolicy.shouldSuppressConfirm(text: "本轮仅供参考，不用动"), true)
        WBHarness.eq("FYI 抑制", AutopilotPolicy.shouldSuppressConfirm(text: "FYI 下周团建"), true)
        WBHarness.eq("普通正文不抑制", AutopilotPolicy.shouldSuppressConfirm(text: "请把周报状态改成进行中"), false)
        WBHarness.eq("空正文不抑制", AutopilotPolicy.shouldSuppressConfirm(text: ""), false)

        WBHarness.group("AutopilotItem payload / undo JSON 编解码往返")
        let payload = ["title": "续费跟进", "detail": "含空格 与 中文", "taskId": "42"]
        let encoded = AutopilotItem.encodeArgs(payload)
        WBHarness.check("encodeArgs 产出合法 JSON", encoded.hasPrefix("{") && encoded.hasSuffix("}"), encoded)
        var item = AutopilotItem()
        item.kind = "create_task"
        item.payload = encoded
        WBHarness.eq("payload 解出与原字典一致", item.args, payload)
        WBHarness.eq("undo 为空时 undoInfo 为空", item.undoInfo, [:])
        item.undo = AutopilotItem.encodeArgs(["taskId": "42", "prevDetail": "旧描述"])
        WBHarness.eq("undo JSON 往返", item.undoInfo, ["taskId": "42", "prevDetail": "旧描述"])
        WBHarness.eq("encodeArgs 空字典往返", AutopilotItem.encodeArgs([String: String]()), "{}")
        var broken = AutopilotItem()
        broken.payload = "{不是 JSON"
        WBHarness.eq("非法 JSON 不崩溃且为空", broken.args, [String: String]())
        broken.payload = "[1,2]"
        WBHarness.eq("非对象 JSON 不崩溃且为空", broken.args, [String: String]())
        broken.payload = "{\"taskId\": 7}"
        WBHarness.eq("数字值转成字符串", broken.args["taskId"] ?? "", "7")

        WBHarness.group("AutopilotItem 状态语义 / kindName / statusName")
        var awaiting = AutopilotItem(kind: "update_task", tier: "confirm", status: "awaiting",
                                     undo: AutopilotItem.encodeArgs(["taskId": "1"]))
        WBHarness.eq("默认新建条目 pending 语义", AutopilotItem().status, "awaiting")
        WBHarness.eq("默认新建条目档位 confirm", AutopilotItem().tier, "confirm")
        WBHarness.eq("isAwaiting", awaiting.isAwaiting, true)
        WBHarness.eq("awaiting 不是 applied", awaiting.isApplied, false)
        WBHarness.eq("确认档即使已执行也不可撤销", {
            awaiting.status = "applied"; return awaiting.canUndo
        }(), false)
        var autoItem = AutopilotItem(kind: "create_task", tier: "auto", status: "awaiting",
                                     undo: AutopilotItem.encodeArgs(["taskId": "9"]))
        WBHarness.eq("自动档 waiting 不可撤销", autoItem.canUndo, false)
        autoItem.status = "applied"
        WBHarness.eq("自动档已执行可撤销", autoItem.canUndo, true)
        autoItem.undo = ""
        WBHarness.eq("自动档无 undo 信息不可撤销", autoItem.canUndo, false)
        autoItem.undo = AutopilotItem.encodeArgs(["taskId": "9"])
        autoItem.status = "undone"
        WBHarness.eq("已撤销不再可撤销", autoItem.canUndo, false)

        WBHarness.eq("kindName 走策略", AutopilotItem(kind: "save_mail_draft").kindName, "存邮件草稿")
        WBHarness.eq("kindName 未知原样", AutopilotItem(kind: "x").kindName, "x")
        WBHarness.eq("tierName 自动", AutopilotItem(tier: "auto").tierName, "自动")
        WBHarness.eq("tierName 确认", AutopilotItem(tier: "confirm").tierName, "待确认")
        WBHarness.eq("statusName awaiting", AutopilotItem(status: "awaiting").statusName, "待确认")
        WBHarness.eq("statusName applied", AutopilotItem(status: "applied").statusName, "已执行")
        WBHarness.eq("statusName skipped", AutopilotItem(status: "skipped").statusName, "已忽略")
        WBHarness.eq("statusName failed", AutopilotItem(status: "failed").statusName, "失败")
        WBHarness.eq("statusName undone", AutopilotItem(status: "undone").statusName, "已撤销")
        WBHarness.eq("statusName 未知原样", AutopilotItem(status: "zzz").statusName, "zzz")

        WBHarness.group("AutopilotPlan 默认值")
        let plan = AutopilotPlan()
        WBHarness.eq("默认不相关", plan.relevant, false)
        WBHarness.eq("默认无动作", plan.actions.isEmpty, true)
        WBHarness.eq("默认摘要为空", plan.summary, "")
    }
}
