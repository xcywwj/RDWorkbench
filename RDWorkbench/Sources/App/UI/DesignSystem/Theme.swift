// 设计系统兼容层：旧名字（WB.* / Card / Chip / StatCard / PageTitle / FieldLabel / wbTextField）保留，
// 内部一律转发到 DesignSystem.swift 的 DS 令牌与组件——旧调用方一行不用改，也不再有第二套实现。
//
// 分层位置：UI/DesignSystem 的「名字映射壳」；新代码直接用 DS*（DSTag / DSButton / dsField 等）。
// 维护注意：
// - 这里只做名字映射和两处历史差异（Card 默认 padding 是紧凑档 20、Chip 允许任意配色），不写布局细节；
// - 圆角 / 描边 / 阴影的实现在 DesignSystem 的 dsCardChrome、dsTagChrome，不要在兼容层再抄一遍；
// - 迁移策略是「页面逐步换成 DS*」，等调用方清零后整个文件可以删掉。

import SwiftUI

// MARK: - 颜色别名（旧代码的 WB.*）

enum WB {
    // 品牌主色（原名 teal，迁移后指向靛蓝主色）
    static let teal = DSColor.primary
    static let tealSoft = DSColor.primarySoft

    // 语义色：文字用深色档，保证在浅底上的对比度
    static let amber = DSColor.warningText
    static let amberSoft = DSColor.warningSoft
    static let blue = DSColor.infoText
    static let blueSoft = DSColor.infoSoft
    static let purple = DSColor.accent
    static let purpleSoft = DSColor.accentSoft
    static let red = DSColor.dangerText
    static let redSoft = DSColor.dangerSoft
    static let green = DSColor.successText
    static let greenSoft = DSColor.successSoft

    // 描边与背景层级
    static let line = DSColor.border
    static let lineStrong = DSColor.borderStrong
    static let bg = DSColor.bg
    static let panel = DSColor.surface

    // 文字层级
    static let text = DSColor.text
    static let sub = DSColor.textMuted
    static let faint = DSColor.textTertiary

    static func color(forStatus s: String) -> Color {
        DSColor.tone(forStatus: s).text
    }

    static func soft(forStatus s: String) -> Color {
        DSColor.tone(forStatus: s).soft
    }

    static func priorityColor(_ p: String) -> Color {
        DSColor.tone(forPriority: p).text
    }
}

// MARK: - 品牌 Logo

enum AppBrand {
    /// 应用内使用的 logo（打包时由 build.sh 拷入 Resources）
    static let logo: NSImage? = Bundle.main
        .url(forResource: "AppLogo", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
}

/// 品牌 logo：优先用真实 logo 图，资源缺失时回退到 SF Symbol
struct BrandLogo: View {
    var size: CGFloat
    var body: some View {
        Group {
            if let img = AppBrand.logo {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "square.stack.3d.up.fill")
                    .foregroundStyle(DSColor.primary)
                    .padding(size * 0.22)
                    .background(DSColor.primarySoft)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 卡片

/// 旧名字 Card → DSCard。唯一的差别是默认内边距沿用历史值（紧凑档 20，DSCard 默认 24）。
struct Card<Content: View>: View {
    var padding: CGFloat = DSSpacing.cardPadding
    @ViewBuilder var content: Content

    var body: some View {
        DSCard(padding: padding) { content }
    }
}

// MARK: - 状态标签

/// 旧名字 Chip → DSTag 的外观。Chip 允许调用方直接给配色（如 WB.red + WB.redSoft），
/// 而 DSTag 只接受 tone，所以这里走共用的 dsTagChrome，保证尺寸/字体与 DSTag 完全一致。
struct Chip: View {
    let text: String
    var color: Color = DSColor.textMuted
    var soft: Color = DSColor.divider
    var body: some View {
        Text(text).dsTagChrome(foreground: color, background: soft)
    }
}

// MARK: - 指标卡

/// 旧名字 StatCard：纵向「标题 + 数值 + 副标题」布局（DSMetricCard 是左侧图标块 + 横排，
/// 两者信息结构不同，只共用卡片外观）。改布局前先确认调用方要的是哪一种指标卡。
struct StatCard: View {
    let title: String
    let value: String
    let subtitle: String
    var color: Color = DSColor.primary
    /// 保留字段：旧调用方会传 soft 配对 color，当前布局只用 color（图标着色）
    var soft: Color = DSColor.primarySoft
    var systemName: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textMuted)
                Spacer(minLength: 0)
                if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(color)
                }
            }
            Text(value)
                .font(DSFont.metricSmall)
                .foregroundStyle(DSColor.text)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(DSColor.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DSSpacing.lg)
        .dsCardChrome()
    }
}

// MARK: - 标题与表单标签

struct PageTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(DSFont.h2).foregroundStyle(DSColor.text)
            Text(subtitle).font(DSFont.caption).foregroundStyle(DSColor.textMuted)
        }
    }
}

struct FieldLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(DSFont.captionStrong)
            .foregroundStyle(DSColor.textSecondary)
    }
}

extension View {
    /// 输入框外观（旧名字）：直接转发 DS 的 dsField（高度恒为 md 34）
    func wbTextField() -> some View {
        self.textFieldStyle(.plain).dsField(height: DSControlSize.md.height)
    }
}
