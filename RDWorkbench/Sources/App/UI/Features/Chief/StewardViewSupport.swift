// 总管事相关页面共用的小工具（拆文件后从各页 private 提升为 internal）。
//
// 分层：UI/Features/Chief 的页面私有支撑，不是设计系统的一部分，不要往别处扩散。
// 维护注意：只是 DSSpacing 的短别名；真要统一间距应改 DesignSystem，而不是往这里加常量。

import SwiftUI

/// DSPacing 的短别名（卡片紧凑内边距）
/// 可见性：原来是 StewardProfileView.swift 里的 file-private，人设页与技能页拆成两个文件后
/// 两边都要用，所以提升为 internal；值本身没动（20），只是换了个文件放。
enum DSPacingCompat {
    static let compact: CGFloat = 20
}
