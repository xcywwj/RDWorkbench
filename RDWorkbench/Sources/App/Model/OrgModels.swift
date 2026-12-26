import Foundation

// 工作空间（个人 / 单位）：一个 OrgItem 对应 orgs 表一行。
//
// 背景：入职新公司后，个人项目、个人 Git 仓库、个人服务器不能混进单位日报；
// 未来还可能有第二、第三个单位。所有业务数据用 org_id 归属到一个空间，
// 切换空间 = 换 current_org_id + 重载列表，页面只看到当前空间的数据。
//
// 约定：
//   · kind = personal 的空间是「个人」，只允许一个（首次建库自动建好），不可归档；
//   · kind = company 的是单位，可建多个；归档（enabled=0）只是从切换菜单里隐藏，数据不动；
//   · 邮箱（mail_*）不参与空间隔离，按用户要求保持全局共享。

struct OrgItem: Identifiable, Hashable {
    var id: Int64 = 0
    var name: String = ""
    var kind: String = "company"     // personal / company
    var note: String = ""
    var sort: Int = 0
    var enabled: Int = 1
    var createdAt: String = ""

    var isPersonal: Bool { kind == "personal" }
    var kindLabel: String { isPersonal ? "个人" : "单位" }
    var icon: String { isPersonal ? "person.crop.circle" : "building.2" }
}

/// 切换空间后广播，页面可以据此清理自己的临时选中态（当前主要靠各页 optional 查找兜底）
extension Notification.Name {
    static let wbOrgChanged = Notification.Name("wbOrgChanged")
}
