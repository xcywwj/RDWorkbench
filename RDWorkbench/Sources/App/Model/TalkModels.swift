// 员工沟通（1on1）模型：一次谈话 TalkItem 与它下面的沟通点 TalkPoint。
//
// 谈话分三段：事前定目标与方案（goal/plan/points）→ 现场勾沟通点 → 谈完复盘（result）。
// points 是 JSON 存进 TEXT 列，由 TalkPoint 自己编解码，其它层不用关心格式。
//
import Foundation

/// 员工沟通谈话（1on1 记录）
struct TalkItem: Identifiable, Hashable {
    var id: Int64 = 0
    var memberId: Int64 = 0
    var talkDate: String = ""
    var place: String = ""
    var category: String = "工作状态"
    var mood: String = "平稳"
    var participants: String = ""
    var summary: String = ""
    var advice: String = ""
    var goal: String = ""          // 本次沟通目的 / 由什么事触发（事前填）
    var plan: String = ""          // AI 沟通方案（目标 / 沟通点 / 开场话术 / 提问 / 成效判断）
    var points: String = ""        // 沟通点清单 JSON（现场对照勾选）
    var result: String = ""        // 沟通后的 AI 复盘（成效判断 + 下一步）
    var status: String = "已沟通"   // 待沟通 / 已沟通
    var createdAt: String = ""

    var isPending: Bool { status == "待沟通" }
    var pointList: [TalkPoint] { TalkPoint.decode(points) }
}

/// 沟通准备里的一个沟通点（谈之前定，谈的时候勾）
struct TalkPoint: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var text: String = ""
    var done: Bool = false

    static func decode(_ json: String) -> [TalkPoint] {
        guard let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([TalkPoint].self, from: data)) ?? []
    }

    static func encode(_ items: [TalkPoint]) -> String {
        guard let data = try? JSONEncoder().encode(items),
              let s = String(data: data, encoding: .utf8) else { return "" }
        return s
    }
}
