// 总管事会话模型：首页 AI 助手侧栏的一条会话。
//
// 消息正文在 steward_chat 表里按 session_id 归属，这里只放会话本身的元信息；
// 侧栏排序用 updatedAt，新消息落库时由 Store 更新它。
// source 记来源渠道（local / feishu）：飞书机器人进来的对话也是会话，侧栏要能看出来源。
//
import Foundation

/// 总管事会话（首页 AI 助手侧栏条目）
struct ChatSession: Identifiable, Hashable {
    var id: Int64 = 0
    var title: String = ""
    var updatedAt: String = ""
    /// 来源渠道：local = 工作台界面，feishu = 飞书机器人（旧库默认 local）
    var source: String = "local"

    /// 侧栏渠道名的短标签（本地会话不显示）
    var channelLabel: String? {
        switch source {
        case "feishu": return "飞书"
        default: return nil
        }
    }
}
