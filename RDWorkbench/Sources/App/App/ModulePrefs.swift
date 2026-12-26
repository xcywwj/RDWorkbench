// 模块开关与「形态」预设：工作台按使用者裁剪模块集合。
//
// 分层位置：App 层的外壳配置，读 NavItem（有哪些模块）+ meta 表（哪些被关掉）；
// 侧栏过滤、通知跳转校验、设置页「模块与形态」卡、--modules / --module-preset 都走这里。
// 维护注意：存储用「禁用清单」（modules_disabled）而不是启用清单，新版本新增的模块默认是开的；
// 首页 / 设置永远开启、总管事不是独立页面；预设名称即 CLI key，改名会让 --module-preset= 失效。

import Foundation

/// 模块开关：同一套代码按人裁成不同「形态」。
///
/// 这是产品化（路线3）的地基：工作台不该强制每个用户都用 14 个模块，
/// 研发管理者、运维、招聘、个人助理各自只需要其中几块。关闭的模块不出现在侧栏，
/// 也不能被通知/总管事跳转打开，数据仍然保留（再打开就回来）。
///
/// 存储：meta 表 `modules_disabled`，逗号分隔的 NavItem rawValue。
enum ModulePrefs {
    static let storageKey = "modules_disabled"

    /// 永远开启：首页是入口，设置是兜底（关掉就没法再打开别的模块了）
    static let alwaysOn: Set<NavItem> = [.dashboard, .settings]

    /// 可开关的模块（总管事不是独立页面，不参与）
    static var switchable: [NavItem] {
        NavItem.allCases.filter { $0 != .assistant && !alwaysOn.contains($0) }
    }

    /// 库里存的是「关掉了哪些」，所以这里返回的是禁用集合
    static func disabledSet() -> Set<NavItem> {
        let raw = DB.shared.metaGet(storageKey) ?? ""
        return Set(raw.split(separator: ",").compactMap { NavItem(rawValue: String($0).trimmingCharacters(in: .whitespaces)) })
    }

    /// 总管事恒为 true：它不是一个独立页面（路由回首页），不算可裁剪模块
    static func isEnabled(_ item: NavItem) -> Bool {
        if item == .assistant { return true }
        if alwaysOn.contains(item) { return true }
        return !disabledSet().contains(item)
    }

    static func setEnabled(_ item: NavItem, _ on: Bool) {
        guard !alwaysOn.contains(item), item != .assistant else { return }
        var s = disabledSet()
        if on { s.remove(item) } else { s.insert(item) }
        persist(s)
    }

    static func enabledCount() -> Int {
        NavItem.allCases.filter { $0 != .assistant && isEnabled($0) }.count
    }

    static func enabledNames() -> [String] {
        NavItem.allCases.filter { $0 != .assistant && isEnabled($0) }.map(\.title)
    }

    // MARK: - 预设形态（一键裁剪）

    struct Preset {
        let name: String
        let summary: String
        let modules: [NavItem]
    }

    /// 5 个形态对应实测过的 5 类使用者：全都要 / 研发管理 / 邮箱运维 / 招聘 / 个人助理。
    /// 全量版用 allCases 而不是硬编码列表，这样新增模块会自动进「全量」，不会漏。
    static let presets: [Preset] = [
        Preset(name: "全量版",
               summary: "全部模块开启，功能最全",
               modules: NavItem.allCases.filter { $0 != .assistant }),
        Preset(name: "研发管理版",
               summary: "项目 · 任务 · 汇报 · 会议 · 日程 · 代码 · 员工沟通",
               modules: [.dashboard, .hermes, .projects, .tasks, .reports, .meetings, .calendar, .git, .talks, .ai, .settings]),
        Preset(name: "邮箱运维版",
               summary: "邮箱中心 · 运维中心 · 总管事",
               modules: [.dashboard, .hermes, .mail, .ops, .ai, .settings]),
        Preset(name: "招聘版",
               summary: "简历与岗位 · 员工沟通 · 总管事",
               modules: [.dashboard, .hermes, .candidates, .talks, .ai, .settings]),
        Preset(name: "个人助理版",
               summary: "首页总管事 · 日程，最轻",
               modules: [.dashboard, .hermes, .calendar, .ai, .settings]),
    ]

    /// 按名字精确匹配：CLI（--module-preset=全量版）和设置页按钮共用，名字就是 key
    static func preset(named name: String) -> Preset? {
        presets.first { $0.name == name }
    }

    /// 应用预设：未列出的模块全部关闭（首页/设置由 alwaysOn 兜底）。
    /// 存的是「禁用集合」，所以以后新增的模块不会被这里误关。
    static func apply(_ preset: Preset) {
        let keep = Set(preset.modules)
        let disabled = NavItem.allCases.filter { $0 != .assistant && !keep.contains($0) }
        persist(Set(disabled))
    }

    private static func persist(_ disabled: Set<NavItem>) {
        DB.shared.metaSet(storageKey, disabled.map(\.rawValue).sorted().joined(separator: ","))
    }
}
