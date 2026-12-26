import SwiftUI
import AppKit

// MARK: - 设计令牌（唯一真值）
//
// 来源：ui/design/index.html「Aurora Glass」+ ui/design/设计规范.md。
// 原则：所有页面只认这里的令牌与组件；颜色 / 字阶 / 控件高度 / 间距 / 圆角不允许页面自建。
//
// 迁移对照（旧 → 新）：
//   WB.teal      → DSColor.primary        WB.tealSoft → DSColor.primarySoft
//   WB.amber     → DSColor.warning        WB.amberSoft→ DSColor.warningSoft
//   WB.green     → DSColor.success        WB.greenSoft→ DSColor.successSoft
//   WB.red       → DSColor.danger         WB.line     → DSColor.border
//   WB.bg        → DSColor.bg             WB.panel    → DSColor.surface
//   WB.text      → DSColor.text           WB.sub      → DSColor.textSecondary
//   WB.faint     → DSColor.textTertiary

func dsHex(_ hex: UInt32, _ alpha: Double = 1) -> Color {
    Color(
        .sRGB,
        red: Double((hex >> 16) & 0xFF) / 255,
        green: Double((hex >> 8) & 0xFF) / 255,
        blue: Double(hex & 0xFF) / 255,
        opacity: alpha
    )
}

enum DSColor {
    // 主色 · 靛蓝 A（切 B 青碧只改这三处：0x0F766E / 0x0B6A63 / 0xE6F4F2）
    static let primary = dsHex(0x4F46E5)
    static let primaryHover = dsHex(0x4338CA)
    static let primarySoft = dsHex(0xEEF2FF)
    static let primaryBorder = dsHex(0x4F46E5, 0.22)
    static let primaryTint = dsHex(0x4F46E5, 0.10)

    // 语义色：文字档全部 ≥4.5:1 on white
    static let success = dsHex(0x047857)
    static let successText = dsHex(0x047857)
    static let successSoft = dsHex(0xE8F7F1)
    static let warning = dsHex(0xB45309)
    static let warningText = dsHex(0xB45309)
    static let warningSoft = dsHex(0xFFF4E3)
    static let danger = dsHex(0xC2263C)
    static let dangerText = dsHex(0xC2263C)
    static let dangerSoft = dsHex(0xFDECEF)
    static let info = dsHex(0x1D4ED8)
    static let infoText = dsHex(0x1D4ED8)
    static let infoSoft = dsHex(0xEAF1FF)

    // 墨色（带极轻蓝味，不用纯黑纯灰）
    static let ink = dsHex(0x1B2340)
    static let text = dsHex(0x1A2238)
    static let textSecondary = dsHex(0x4B5568)
    static let textMuted = dsHex(0x5C6780)
    static let textTertiary = dsHex(0x5C6780)   // 替代旧 #9CA3AF（2.54:1）
    static let textFaint = dsHex(0x7A8499)      // 仅装饰，不承载信息

    // 中性面 / 描边
    static let bg = dsHex(0xF2F4FA)
    static let surface = dsHex(0xFFFFFF)
    static let surfaceAlt = dsHex(0xF7F8FC)
    static let border = dsHex(0x1B2340, 0.09)
    static let borderStrong = dsHex(0x1B2340, 0.16)
    static let borderSoft = Color.white.opacity(0.60)
    static let divider = dsHex(0x1B2340, 0.09)
    static let line = dsHex(0x1B2340, 0.09)
    static let lineStrong = dsHex(0x1B2340, 0.16)

    // 结构化玻璃面（内容区域一律实色，不用这些）
    static let glassSidebar = Color.white.opacity(0.62)
    static let glassTitlebar = Color.white.opacity(0.52)
    static let glassCard = Color.white.opacity(0.70)
    static let glassOverlay = Color.white.opacity(0.84)
    static let mask = dsHex(0x1C2242, 0.20)
    static let hairline = Color.white.opacity(0.82)
    static let edge = Color.white.opacity(0.60)

    // 阴影用色（带蓝味，不用纯黑）
    static let shadow = dsHex(0x1F2650, 0.09)
    static let shadowSoft = dsHex(0x1F2650, 0.065)
    static let shadowStrong = dsHex(0x1F2650, 0.18)

    // 辅助强调色
    static let accent = dsHex(0x0D9488)
    static let accentSoft = dsHex(0xE6F4F2)
    static let accentWarm = dsHex(0xD97706)

    // 兼容旧名字（旧代码仍引用 sidebar / gradient；实际页面不再使用深色侧栏）
    static let sidebar = dsHex(0x4338CA)
    static let sidebarItemActive = Color.white.opacity(0.16)
    static let sidebarText = Color.white
    static let sidebarTextDim = dsHex(0xC7D2FE)
    static let gradientStart = dsHex(0x6366F1)
    static let gradientEnd = dsHex(0x8B5CF6)
    static var heroGradient: LinearGradient {
        LinearGradient(colors: [gradientStart, gradientEnd], startPoint: .leading, endPoint: .trailing)
    }

    /// 状态 → 主色（对应设计稿状态标签）
    static func tone(forStatus status: String) -> (text: Color, soft: Color) {
        switch status {
        case "进行中", "在岗", "已提交":
            return (primaryHover, primarySoft)
        case "已完成", "已通过", "已上线":
            return (successText, successSoft)
        case "出差":
            return (infoText, infoSoft)
        case "待评审", "待审批", "请假":
            return (warningText, warningSoft)
        case "阻塞", "已暂停", "延误", "离职":
            return (dangerText, dangerSoft)
        default:
            return (textMuted, surfaceAlt)
        }
    }

    /// 优先级 → 主色
    static func tone(forPriority priority: String) -> (text: Color, soft: Color) {
        switch priority {
        case "高": return (dangerText, dangerSoft)
        case "中": return (warningText, warningSoft)
        default: return (textMuted, surfaceAlt)
        }
    }
}

// MARK: - 字阶（8 档，角色唯一）

enum DSFont {
    /// 页面主标题 30 / 700 圆体
    static let display = Font.system(size: 30, weight: .bold, design: .rounded)
    /// 区块大标题 22 / 700 圆体
    static let h1 = Font.system(size: 22, weight: .bold, design: .rounded)
    /// 卡片组标题 17 / 600
    static let h2 = Font.system(size: 17, weight: .semibold)
    /// 卡片标题 15 / 600
    static let h3 = Font.system(size: 15, weight: .semibold)
    /// 正文 / 表单 14 / 400
    static let body = Font.system(size: 14, weight: .regular)
    static let bodyStrong = Font.system(size: 14, weight: .medium)
    /// 字段标签 / md 按钮 13 / 500
    static let label = Font.system(size: 13, weight: .medium)
    /// 辅助说明 / 副标题 12 / 400
    static let caption = Font.system(size: 12, weight: .regular)
    static let captionStrong = Font.system(size: 12, weight: .medium)
    /// 分组名 / 徽标 11 / 600 + 0.08em
    static let overline = Font.system(size: 11, weight: .semibold)
    static let micro = Font.system(size: 11, weight: .medium)
    /// 统计数值 32 / 600 等宽
    static let metric = Font.system(size: 32, weight: .semibold, design: .monospaced)
    static let metricSmall = Font.system(size: 28, weight: .semibold, design: .monospaced)
    /// 等宽数字（日期 / 计数）
    static let mono = Font.system(size: 11, weight: .regular, design: .monospaced)
    static let monoStrong = Font.system(size: 11, weight: .semibold, design: .monospaced)
}

// MARK: - 控件尺寸（28 / 34 / 40，唯一真值）

enum DSControlSize {
    case sm, md, lg

    var height: CGFloat {
        switch self {
        case .sm: return 28
        case .md: return 34
        case .lg: return 40
        }
    }

    var radius: CGFloat {
        switch self {
        case .sm: return 7
        case .md: return 9
        case .lg: return 11
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .sm: return 10
        case .md: return 14
        case .lg: return 18
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .sm: return 12
        case .md: return 13
        case .lg: return 14
        }
    }

    var fontWeight: Font.Weight {
        switch self {
        case .sm: return .medium
        case .md: return .medium
        case .lg: return .semibold
        }
    }

    var font: Font { .system(size: fontSize, weight: fontWeight) }

    var iconSize: CGFloat {
        switch self {
        case .sm: return 13
        case .md: return 14
        case .lg: return 15
        }
    }
}

// MARK: - 间距 / 圆角

enum DSSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 40

    /// 页面外边距（设计稿实际 26）
    static let pagePadding: CGFloat = 26
    /// 卡片内边距
    static let cardPadding: CGFloat = 20
    static let cardPaddingCompact: CGFloat = 14
    /// 卡片间距
    static let sectionGap: CGFloat = 16
    /// 页头内边距
    static let pageBarPaddingH: CGFloat = 26
    static let pageBarPaddingTop: CGFloat = 18
    static let pageBarPaddingBottom: CGFloat = 14
}

enum DSRadius {
    static let window: CGFloat = 14
    static let tag: CGFloat = 7
    static let control: CGFloat = 9
    static let tile: CGFloat = 12
    static let card: CGFloat = 16
    static let banner: CGFloat = 20
    static let pill: CGFloat = 999
}

// MARK: - 玻璃材质

/// AppKit 的真实磨砂玻璃：blending = .withinWindow 时取窗口内的极光背景，
/// 比 SwiftUI Material 更接近设计稿（浅色、可透出低饱和环境光）。
struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blending: NSVisualEffectView.BlendingMode = .withinWindow
    var state: NSVisualEffectView.State = .followsWindowActiveState
    var emphasized: Bool = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = state
        view.isEmphasized = emphasized
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blending
        nsView.state = state
        nsView.isEmphasized = emphasized
    }
}

/// 桌面环境光：低饱和、多点、无装饰图形。玻璃能透出颜色，是整套视觉的唯一来源。
struct AuroraBackground: View {
    var body: some View {
        GeometryReader { geo in
            let maxR = max(geo.size.width, geo.size.height)
            ZStack {
                LinearGradient(
                    colors: [dsHex(0xF8F9FD), dsHex(0xEDF0F8), dsHex(0xF5F3FB)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(colors: [dsHex(0x6366F1, 0.34), .clear],
                               center: UnitPoint(x: 0.10, y: 0.04),
                               startRadius: 0, endRadius: maxR * 0.72)
                RadialGradient(colors: [dsHex(0x2DD4BF, 0.30), .clear],
                               center: UnitPoint(x: 0.92, y: 0.08),
                               startRadius: 0, endRadius: maxR * 0.62)
                RadialGradient(colors: [dsHex(0xFBBF24, 0.24), .clear],
                               center: UnitPoint(x: 0.82, y: 0.92),
                               startRadius: 0, endRadius: maxR * 0.72)
                RadialGradient(colors: [dsHex(0xF472B6, 0.18), .clear],
                               center: UnitPoint(x: 0.16, y: 0.88),
                               startRadius: 0, endRadius: maxR * 0.62)
                RadialGradient(colors: [Color.white.opacity(0.58), .clear],
                               center: UnitPoint(x: 0.50, y: 0.45),
                               startRadius: 0, endRadius: maxR * 0.55)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// 结构性玻璃面（侧栏 / 顶栏 / 卡片 / 浮层）。内容区不要用。
    func dsGlassSurface(cornerRadius: CGFloat = DSRadius.card,
                        tint: Double = 0.30,
                        material: NSVisualEffectView.Material = .underWindowBackground) -> some View {
        self.background {
            ZStack {
                VisualEffectView(material: material, blending: .withinWindow)
                Color.white.opacity(tint)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(0.001))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - 效果

enum DSShadow {
    /// 卡片：内高光（调用方叠 1px 白描边）+ 带蓝味外柔影
    static func card() -> [DSShadowLayer] {
        [
            DSShadowLayer(color: DSColor.shadow, y: 1, blur: 3),
            DSShadowLayer(color: DSColor.shadow, y: 8, blur: 24)
        ]
    }

    /// 玻璃大卡
    static func glass() -> [DSShadowLayer] {
        [
            DSShadowLayer(color: DSColor.shadow, y: 1, blur: 3),
            DSShadowLayer(color: DSColor.shadow, y: 10, blur: 34)
        ]
    }

    /// 浮层 / 弹窗
    static func overlay() -> [DSShadowLayer] {
        [
            DSShadowLayer(color: DSColor.shadow, y: 4, blur: 12),
            DSShadowLayer(color: DSColor.shadowStrong, y: 24, blur: 64)
        ]
    }

    /// 主按钮（品牌色投影）
    static func primaryButton() -> [DSShadowLayer] {
        [DSShadowLayer(color: DSColor.primary.opacity(0.22), y: 4, blur: 12)]
    }
}

struct DSShadowLayer {
    let color: Color
    let x: CGFloat
    let y: CGFloat
    let blur: CGFloat

    init(color: Color, x: CGFloat = 0, y: CGFloat, blur: CGFloat) {
        self.color = color
        self.x = x
        self.y = y
        self.blur = blur
    }
}

extension View {
    /// 叠加一组分层阴影（SwiftUI 原生 .shadow 只支持单层）
    func dsShadow(_ layers: [DSShadowLayer]) -> some View {
        layers.reduce(AnyView(self)) { view, layer in
            AnyView(view.shadow(color: layer.color, radius: layer.blur, x: layer.x, y: layer.y))
        }
    }
}

// MARK: - 共用外观

extension View {
    /// 卡片外观：系统薄材质 + 70% 白 + 1px 白描边 + 带蓝味柔影。
    func dsCardChrome(elevated: Bool = true) -> some View {
        self
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                        .fill(Color.white.opacity(0.62))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                    .strokeBorder(DSColor.edge, lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.92), Color.white.opacity(0.0)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.8
                    )
            )
            .dsShadow(elevated ? DSShadow.card() : [])
    }

    /// 内容实色卡（表格 / 终端 / 长文阅读区）
    func dsSolidCardChrome(elevated: Bool = true) -> some View {
        self
            .background(DSColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                    .strokeBorder(DSColor.border, lineWidth: 1)
            )
            .dsShadow(elevated ? DSShadow.card() : [])
    }

    /// 标签外观：11pt 中黑字 + 7pt 圆角 + 22pt 定高 + 1px 描边。
    func dsTagChrome(foreground: Color, background: Color, border: Color = .clear) -> some View {
        self
            .font(DSFont.micro)
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.tag, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.tag, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
    }
}

// MARK: - 卡片

struct DSCard<Content: View>: View {
    var padding: CGFloat = DSSpacing.cardPadding
    var elevated: Bool = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCardChrome(elevated: elevated)
    }
}

extension View {
    /// 把任意视图包成设计稿里的玻璃卡片
    func dsCard(padding: CGFloat = DSSpacing.cardPadding, elevated: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 0) { self }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCardChrome(elevated: elevated)
    }

    /// 内容实色卡
    func dsSolidCard(padding: CGFloat = DSSpacing.cardPadding) -> some View {
        VStack(alignment: .leading, spacing: 0) { self }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSolidCardChrome()
    }
}

// MARK: - 标签

struct DSTag: View {
    enum Tone { case primary, success, warning, danger, info, neutral }

    let text: String
    var tone: Tone = .neutral

    var body: some View {
        Text(text).dsTagChrome(foreground: foreground, background: background, border: border)
    }

    private var foreground: Color {
        switch tone {
        case .primary: return DSColor.primaryHover
        case .success: return DSColor.successText
        case .warning: return DSColor.warningText
        case .danger: return DSColor.dangerText
        case .info: return DSColor.infoText
        case .neutral: return DSColor.textMuted
        }
    }

    private var background: Color {
        switch tone {
        case .primary: return DSColor.primarySoft
        case .success: return DSColor.successSoft
        case .warning: return DSColor.warningSoft
        case .danger: return DSColor.dangerSoft
        case .info: return DSColor.infoSoft
        case .neutral: return DSColor.surfaceAlt
        }
    }

    private var border: Color {
        switch tone {
        case .primary: return DSColor.primaryBorder
        case .success: return DSColor.success.opacity(0.18)
        case .warning: return DSColor.warning.opacity(0.18)
        case .danger: return DSColor.danger.opacity(0.18)
        case .info: return DSColor.info.opacity(0.18)
        case .neutral: return DSColor.border
        }
    }

    /// 按业务状态字自动取色
    static func status(_ status: String) -> DSTag {
        let tone: Tone
        switch status {
        case "进行中", "在岗", "已提交": tone = .primary
        case "已完成", "已通过", "已上线": tone = .success
        case "待评审", "待审批", "请假": tone = .warning
        case "延后处理": tone = .info
        case "出差": tone = .info
        case "阻塞", "已暂停", "延误", "离职", "废弃任务": tone = .danger
        default: tone = .neutral
        }
        return DSTag(text: status, tone: tone)
    }

    static func priority(_ priority: String) -> DSTag {
        let tone: Tone
        switch priority {
        case "高": tone = .danger
        case "中": tone = .warning
        default: tone = .neutral
        }
        return DSTag(text: priority, tone: tone)
    }
}

/// 计数胶囊（看板列头 / 卡片标题后的数字）
struct DSCountBadge: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(DSFont.monoStrong)
            .foregroundStyle(DSColor.textMuted)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Color.white.opacity(0.80))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(DSColor.border, lineWidth: 1))
    }
}

// MARK: - 图标块

struct DSIconTile: View {
    let systemName: String
    var tint: Color = DSColor.primary
    var soft: Color = DSColor.primarySoft
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(soft)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: systemName)
                    .font(.system(size: size * 0.5, weight: .regular))
                    .foregroundStyle(tint)
            )
    }
}

// MARK: - 指标卡（设计稿：纵向，顶部图标 + 标签，32pt 等宽数字）

struct DSMetricCard: View {
    let title: String
    let value: String
    let systemName: String
    var caption: String? = nil
    var tint: Color = DSColor.primary
    var soft: Color = DSColor.primarySoft

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                DSIconTile(systemName: systemName, tint: tint, soft: soft, size: 32)
                Text(title)
                    .font(DSFont.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(DSColor.textSecondary)
                Spacer(minLength: 0)
            }
            Text(value)
                .font(DSFont.metric)
                .foregroundStyle(DSColor.text)
                .tracking(-1.2)
                .lineLimit(1)
                .padding(.top, 12)
            Text(caption ?? "")
                .font(.system(size: 11))
                .foregroundStyle(DSColor.textMuted)
                .lineLimit(1)
                .padding(.top, 1)
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                    .fill(Color.white.opacity(0.62))
                Circle()
                    .fill(soft)
                    .frame(width: 90, height: 90)
                    .blur(radius: 6)
                    .opacity(0.5)
                    .offset(x: 30, y: -32)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .strokeBorder(DSColor.edge, lineWidth: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.92), .clear],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.8
                )
        )
        .dsShadow(DSShadow.card())
    }
}

// MARK: - 按钮

struct DSButton: View {
    enum Kind { case primary, secondary, ghost, danger }

    let title: String
    var icon: String? = nil
    var kind: Kind = .primary
    var size: DSControlSize = .md
    /// 兼容旧调用方；传了就优先用旧高度
    var height: CGFloat? = nil
    let action: () -> Void

    @State private var hovering = false

    init(title: String,
         icon: String? = nil,
         kind: Kind = .primary,
         size: DSControlSize = .md,
         height: CGFloat? = nil,
         action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.kind = kind
        self.size = size
        self.height = height
        self.action = action
    }

    private var h: CGFloat { height ?? size.height }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: size.iconSize, weight: .medium))
                }
                Text(title)
                    .font(.system(size: size.fontSize, weight: size.fontWeight))
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .ghost ? 8 : size.horizontalPadding)
            .frame(height: h)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: size.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size.radius, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: strokeWidth)
            )
            .dsShadow(kind == .primary ? DSShadow.primaryButton() : [])
            .opacity(hovering ? 0.94 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .secondary: return DSColor.textSecondary
        case .ghost: return DSColor.primaryHover
        case .danger: return DSColor.dangerText
        }
    }

    private var background: Color {
        switch kind {
        case .primary: return hovering ? DSColor.primaryHover : DSColor.primary
        case .secondary: return hovering ? Color.white : Color.white.opacity(0.72)
        case .ghost: return hovering ? DSColor.primaryTint : .clear
        case .danger: return hovering ? dsHex(0xFBDDE2) : DSColor.dangerSoft
        }
    }

    private var strokeColor: Color {
        switch kind {
        case .primary: return .clear
        case .secondary: return hovering ? DSColor.primaryBorder : DSColor.borderStrong
        case .ghost: return .clear
        case .danger: return DSColor.danger.opacity(0.22)
        }
    }

    private var strokeWidth: CGFloat {
        kind == .primary || kind == .ghost ? 0 : 1
    }
}

// MARK: - 按钮样式

struct DSPrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    var size: DSControlSize = .md

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size.fontSize, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, size.horizontalPadding)
            .frame(height: height)
            .background(configuration.isPressed ? DSColor.primaryHover : DSColor.primary)
            .clipShape(RoundedRectangle(cornerRadius: size.radius, style: .continuous))
            .dsShadow(DSShadow.primaryButton())
            .opacity(configuration.isPressed ? 0.96 : 1)
    }
}

struct DSSecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    var size: DSControlSize = .md
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size.fontSize, weight: .medium))
            .foregroundStyle(DSColor.textSecondary)
            .padding(.horizontal, size.horizontalPadding)
            .frame(height: height)
            .background(Color.white.opacity(hovering ? 1 : 0.72))
            .clipShape(RoundedRectangle(cornerRadius: size.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size.radius, style: .continuous)
                    .strokeBorder(hovering ? DSColor.primaryBorder : DSColor.borderStrong, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.9 : 1)
            .onHover { hovering = $0 }
    }
}

extension ButtonStyle where Self == DSPrimaryButtonStyle {
    static var dsPrimary: DSPrimaryButtonStyle { DSPrimaryButtonStyle() }
}

extension ButtonStyle where Self == DSSecondaryButtonStyle {
    static var dsSecondary: DSSecondaryButtonStyle { DSSecondaryButtonStyle() }
}

// MARK: - 输入框

struct DSFieldModifier: ViewModifier {
    var focused: Bool = false
    var invalid: Bool = false
    var height: CGFloat = 34

    func body(content: Content) -> some View {
        content
            .font(DSFont.label)
            .foregroundStyle(DSColor.text)
            .padding(.horizontal, 11)
            .frame(height: height)
            .background(Color.white.opacity(0.78))
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: focused || invalid ? 1.5 : 1)
            )
    }

    private var borderColor: Color {
        if invalid { return DSColor.danger }
        return focused ? DSColor.primary : DSColor.borderStrong
    }
}

extension View {
    /// 输入框外观（默认 / 聚焦 / 错误三态）。高度恒为 34（md）。
    func dsField(focused: Bool = false, invalid: Bool = false, height: CGFloat = 34) -> some View {
        modifier(DSFieldModifier(focused: focused, invalid: invalid, height: height))
    }

    /// 多行输入框外观
    func dsTextArea(invalid: Bool = false) -> some View {
        self
            .scrollContentBackground(.hidden)
            .font(DSFont.body)
            .foregroundStyle(DSColor.text)
            .padding(11)
            .background(Color.white.opacity(0.78))
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                    .strokeBorder(invalid ? DSColor.danger : DSColor.borderStrong, lineWidth: 1)
            )
    }
}

// MARK: - 表单字段

struct DSFormField<Content: View>: View {
    let label: String
    var required: Bool = false
    var hint: String? = nil
    var error: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text(label)
                    .font(DSFont.micro)
                    .fontWeight(.semibold)
                    .foregroundStyle(DSColor.textSecondary)
                if required {
                    Text("*").font(DSFont.micro).foregroundStyle(DSColor.danger)
                }
            }
            content
            if let error {
                Text(error).font(DSFont.caption).foregroundStyle(DSColor.dangerText)
            } else if let hint {
                Text(hint).font(DSFont.caption).foregroundStyle(DSColor.textMuted)
            }
        }
    }
}

// MARK: - 区块标题

struct DSSectionHeader: View {
    let title: String
    var caption: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(DSFont.h3)
                .foregroundStyle(DSColor.text)
            if let caption {
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(DSColor.textMuted)
            }
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DSColor.primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 分段控件（Tab，不是按钮）

struct DSSegment: View {
    let items: [String]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                Button {
                    selection = item
                } label: {
                    Text(item)
                        .font(.system(size: 12, weight: selection == item ? .semibold : .medium))
                        .foregroundStyle(selection == item ? DSColor.primaryHover : DSColor.textMuted)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background {
                            if selection == item {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white)
                                    .shadow(color: DSColor.shadow, radius: 3, x: 0, y: 1)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(dsHex(0x1B2340, 0.05))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DSColor.border, lineWidth: 1))
    }
}

// MARK: - 进度条

struct DSProgressBar: View {
    let value: Double
    var tint: Color = DSColor.primary
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(dsHex(0x1B2340, 0.08))
                Capsule()
                    .fill(LinearGradient(colors: [DSColor.primary, DSColor.accent],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(4, min(1, value)) * geo.size.width)
            }
        }
        .frame(height: height)
    }
}

// MARK: - 头像

struct DSAvatar: View {
    let name: String
    var size: CGFloat = 32

    private var initial: String {
        String(name.trimmingCharacters(in: .whitespaces).prefix(1))
    }

    var body: some View {
        Circle()
            .fill(DSColor.primarySoft)
            .frame(width: size, height: size)
            .overlay(
                Text(initial)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(DSColor.primaryHover)
            )
            .overlay(Circle().strokeBorder(DSColor.primaryBorder, lineWidth: 1))
    }
}

// MARK: - 页头 / 页面骨架

/// 页头：display 30 圆体标题 + 12pt 说明 + 右对齐操作组。
struct DSPageBar: View {
    let title: String
    let subtitle: String
    var actions: AnyView? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DSFont.display)
                    .tracking(-0.9)
                    .foregroundStyle(DSColor.text)
                    .lineLimit(1)
                Text(subtitle)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let actions {
                HStack(spacing: 8) { actions }
            }
        }
        .padding(.horizontal, DSSpacing.pageBarPaddingH)
        .padding(.top, DSSpacing.pageBarPaddingTop)
        .padding(.bottom, DSSpacing.pageBarPaddingBottom)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0.0)],
                           startPoint: .top, endPoint: .bottom)
        )
        .overlay(alignment: .bottom) {
            Rectangle().fill(DSColor.line).frame(height: 1)
        }
    }
}

/// 旧名字：页头只给副标题的调用方仍然可用；新页面一律用 DSPageScaffold。
struct DSPageHeader: View {
    var title: String? = nil
    let subtitle: String
    var actions: AnyView? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title {
                Text(title)
                    .font(DSFont.display)
                    .tracking(-0.9)
                    .foregroundStyle(DSColor.text)
            }
            Text(subtitle)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textMuted)
        }
    }
}

/// 统一页面骨架：固定页头 → 26pt 内容栅格（可滚动）。所有模块页只换 content，不再各写页头/留白。
struct DSPageScaffold<Content: View>: View {
    let title: String
    let subtitle: String
    var actions: AnyView? = nil
    var scrollEnabled: Bool = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            DSPageBar(title: title, subtitle: subtitle, actions: actions)
            if scrollEnabled {
                ScrollView(.vertical, showsIndicators: false) {
                    content
                        .padding(.horizontal, DSSpacing.pagePadding)
                        .padding(.top, 22)
                        .padding(.bottom, 30)
                }
            } else {
                content
                    .padding(.horizontal, DSSpacing.pagePadding)
                    .padding(.top, 22)
                    .padding(.bottom, 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.30))
    }
}

/// 页内工具条：说明文字 + 弹性空间 + 右侧控件组。
struct DSToolbar<Content: View>: View {
    let description: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            if !description.isEmpty {
                Text(description)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 16)
    }
}

// MARK: - 状态视图（空 / 加载 / 错误）

struct DSEmptyState: View {
    var systemName: String = "tray"
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(DSColor.primarySoft)
                .frame(width: 52, height: 52)
                .overlay(
                    Image(systemName: systemName)
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(DSColor.primary)
                )
            Text(title).font(DSFont.label).fontWeight(.semibold).foregroundStyle(DSColor.text)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(DSColor.textMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                DSButton(title: actionTitle, kind: .secondary, size: .md, action: action)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

struct DSLoadingState: View {
    var title: String = "正在加载"

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(DSColor.primary)
            Text(title).font(DSFont.label).fontWeight(.semibold).foregroundStyle(DSColor.text)
            VStack(spacing: 8) {
                skeletonBar(widthRatio: 1.0)
                skeletonBar(widthRatio: 0.82)
            }
            .padding(.horizontal, 32)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    private func skeletonBar(widthRatio: CGFloat) -> some View {
        GeometryReader { geo in
            Capsule()
                .fill(DSColor.divider)
                .frame(width: geo.size.width * widthRatio, height: 12)
        }
        .frame(height: 12)
    }
}

struct DSErrorState: View {
    var title: String = "加载失败"
    let message: String
    var retryTitle: String = "重新加载"
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Circle()
                .fill(DSColor.dangerSoft)
                .frame(width: 52, height: 52)
                .overlay(
                    Image(systemName: "exclamationmark")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(DSColor.danger)
                )
            Text(title).font(DSFont.label).fontWeight(.semibold).foregroundStyle(DSColor.text)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(DSColor.textMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let retry {
                DSButton(title: retryTitle, kind: .secondary, action: retry)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}
