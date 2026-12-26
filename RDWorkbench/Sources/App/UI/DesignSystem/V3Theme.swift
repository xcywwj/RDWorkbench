import SwiftUI

// v3「Atmosphere / 氛围工作台」设计令牌 —— 与 ui/design/DESIGN-SPEC.md §5 +
// ui/design/DESIGN-SPEC-子页面.md 一一对应（2026-12-18 新设计稿）。
//
// 分层位置：UI/DesignSystem 的唯一视觉真值（v3 页面只认 V3Color / V3Font / V3Metric + V3 组件）。
// 与旧 DSColor 的关系：旧的 Aurora Glass（v2）仍被尚未重做的设置子卡、弹窗等内部使用；
// 页面外壳与 13 个主页面改用 V3。等旧页面全部迁移完，DSColor 与兼容层可移除。

enum V3Color {
    // 画布与氛围
    static let canvas = dsHex(0xEEF1F8)
    static let atmosphere1 = dsHex(0x4F46E5, 0.16)   // 靛蓝紫，左上
    static let atmosphere2 = dsHex(0x3B6CFF, 0.14)   // 冷蓝，右上
    static let atmosphere3 = dsHex(0xD97706, 0.10)   // 琥珀，底部

    // Hero 深底
    static let heroBG = dsHex(0x141721)
    static let heroText = dsHex(0xEEF2FF)
    static let heroMuted = dsHex(0xEEF2FF, 0.66)
    static let heroLine = dsHex(0xEEF2FF, 0.14)

    // 玻璃与实底
    static let glass = Color.white.opacity(0.62)
    static let surface = Color.white
    static let surfaceAlt = dsHex(0xF7F8FC)
    static let borderGlass = Color.white.opacity(0.86)

    // 品牌
    static let brand = dsHex(0x4F46E5)
    static let brandHover = dsHex(0x4338CA)
    static let brandAccent = dsHex(0x6366F1)
    static let brandSoft = dsHex(0x4F46E5, 0.08)
    static let brandLine = dsHex(0x4F46E5, 0.22)
    static let accent = dsHex(0xD97706)
    static let accentSoft = dsHex(0xFFF4E3)

    // 文字
    static let text = dsHex(0x1A2238)
    static let text2 = dsHex(0x4B5568)
    static let text3 = dsHex(0x5C6780)
    static let textFaint = dsHex(0x8A93A6)

    // 描边
    static let line = dsHex(0x1B2340, 0.10)
    static let lineStrong = dsHex(0x1B2340, 0.16)
    static let neutralBg = dsHex(0x1B2340, 0.06)

    // 语义色
    static let success = dsHex(0x0B8A5B)
    static let successBg = dsHex(0xE8F7F1)
    static let warning = dsHex(0xB45309)
    static let warningBg = dsHex(0xFFF4E3)
    static let danger = dsHex(0xC2263C)
    static let dangerBg = dsHex(0xFDECEF)
    static let info = dsHex(0x1D4ED8)
    static let infoBg = dsHex(0xEAF1FF)

    // 兼容旧名字（部分子视图直接读 DSColor 语义色，v3 页面统一走上面这组）
    static let successText = success
    static let warningText = warning
    static let dangerText = danger
    static let infoText = info

    // 阴影
    static let shadow = dsHex(0x1F2650, 0.08)
    static let shadowTask = dsHex(0x1F2650, 0.06)
    static let shadowFloat = dsHex(0x1F2650, 0.16)
}

enum V3Font {
    static let anchor = Font.system(size: 72, weight: .bold, design: .rounded)
    static let h1 = Font.system(size: 30, weight: .bold)
    static let h2 = Font.system(size: 18, weight: .semibold)
    static let h3 = Font.system(size: 15, weight: .semibold)
    static let body = Font.system(size: 14)
    static let bodyStrong = Font.system(size: 14, weight: .medium)
    static let label = Font.system(size: 13, weight: .medium)
    static let labelStrong = Font.system(size: 13, weight: .semibold)
    static let caption = Font.system(size: 12)
    static let captionStrong = Font.system(size: 12, weight: .semibold)
    static let micro = Font.system(size: 11, weight: .semibold)
    static let microRegular = Font.system(size: 11)
    static let tag = Font.system(size: 10, weight: .semibold)

    static func num(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

enum V3Metric {
    static let dockWidth: CGFloat = 76
    static let topbarHeight: CGFloat = 60
    static let pagePadH: CGFloat = 28
    static let pagePadTop: CGFloat = 24
    static let pagePadBottom: CGFloat = 28
    static let gap: CGFloat = 16
    static let panelRadius: CGFloat = 18
    static let cardRadius: CGFloat = 12
    static let controlRadius: CGFloat = 9
    static let tagRadius: CGFloat = 6
    static let controlHeight: CGFloat = 34
}

extension View {
    /// v3 页面内容边距：24 / 28 / 28（与设计稿 `.view` 一致）。
    func v3PagePadding() -> some View {
        self
            .padding(.horizontal, V3Metric.pagePadH)
            .padding(.top, V3Metric.pagePadTop)
            .padding(.bottom, V3Metric.pagePadBottom)
    }
}
