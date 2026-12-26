import SwiftUI

// MARK: - 邮件标签 → 设计系统色档
//
// 分类规则（Service/Mail/MailRules）只认「工作/通知/营销/告警」这几个字符串，
// 至于标签长什么颜色属于展示层的事——所以这个映射放在 UI 侧做继承扩展，
// Service 层不再反向 import 设计系统类型（分层规矩：UI 可以依赖 Service，反过来不行）。
//
// 调用方式不变：MailRules.tone("告警")，Swift 在同一 module 里能找到这个扩展。

extension MailRules {
    /// 分类标签的配色档（与规则引擎的判定顺序无关，纯展示映射）
    static func tone(_ label: String) -> DSTag.Tone {
        switch label {
        case "告警": return .danger
        case "工作": return .primary
        case "通知": return .info
        case "营销": return .neutral
        default: return .neutral
        }
    }

    /// v3 标签档位（V3Tag：告警=红 / 工作=品牌 / 通知=蓝 / 营销=中性）。
    static func v3Tone(_ label: String) -> V3Tag.Tone {
        switch label {
        case "告警": return .high
        case "工作": return .brand
        case "通知": return .doing
        default: return .neutral
        }
    }
}
