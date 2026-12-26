import SwiftUI

// v3「Atmosphere」共用组件 —— 13 个主页面与无设计稿页面统一用这一套。
// 所有尺寸 / 颜色来自 V3Theme.swift（对应 ui/design/*.html 的 CSS token）。

// MARK: - 背景

/// 画布 + 三团氛围光斑（对应 CSS body 的 radial-gradient 三层 + #EEF1F8 底色）。
struct V3Backdrop: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                V3Color.canvas
                RadialGradient(colors: [V3Color.atmosphere1, .clear],
                               center: .center, startRadius: 0, endRadius: 330)
                    .frame(width: 680, height: 520)
                    .position(x: w * 0.06, y: h * -0.06)
                RadialGradient(colors: [V3Color.atmosphere2, .clear],
                               center: .center, startRadius: 0, endRadius: 350)
                    .frame(width: 720, height: 560)
                    .position(x: w * 0.96, y: h * 0.02)
                RadialGradient(colors: [V3Color.atmosphere3, .clear],
                               center: .center, startRadius: 0, endRadius: 430)
                    .frame(width: 860, height: 420)
                    .position(x: w * 0.52, y: h * 1.08)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - 面板 / 卡片外观

/// 玻璃面板：系统薄材质 + 62% 白 + 1px 白描边（86%）+ 18pt 圆角 + 大柔影。
struct V3GlassSurface: ViewModifier {
    var radius: CGFloat = V3Metric.panelRadius

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color.white.opacity(0.62))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(V3Color.borderGlass, lineWidth: 1)
            }
            .shadow(color: V3Color.shadow, radius: 18, x: 0, y: 12)
    }
}

extension View {
    func v3Glass(radius: CGFloat = V3Metric.panelRadius) -> some View {
        modifier(V3GlassSurface(radius: radius))
    }

    /// 任务卡 / 列表项实底白卡（12pt 圆角、1px line、轻阴影）。
    func v3SolidCard(radius: CGFloat = V3Metric.cardRadius, elevated: Bool = true) -> some View {
        self
            .background(V3Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(V3Color.line, lineWidth: 1)
            }
            .shadow(color: elevated ? V3Color.shadowTask : .clear, radius: 4, x: 0, y: 2)
    }
}

/// 内容面板（玻璃卡），可选内边距 + 撑满剩余高度。
struct V3Panel<Content: View>: View {
    var padding: CGFloat = 0
    var fill: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity,
                   maxHeight: fill ? .infinity : nil,
                   alignment: .topLeading)
            .v3Glass()
    }
}

/// 面板头：左标题（18 semibold）+ 右控件，底边 1px 分隔。高度 50 起。
struct V3PanelHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title)
                    .font(V3Font.h2)
                    .foregroundStyle(V3Color.text)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(V3Font.caption)
                        .foregroundStyle(V3Color.text3)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 50)
        .overlay(alignment: .bottom) {
            Rectangle().fill(V3Color.line).frame(height: 1)
        }
    }
}

extension V3PanelHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

// MARK: - 页面容器

/// 页面骨架：上 24 / 左右 28 / 下 28，控件间距 16；可选整体滚动。
struct V3Page<Content: View>: View {
    var scroll: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        Group {
            if scroll {
                ScrollView(.vertical, showsIndicators: false) {
                    inner
                }
            } else {
                inner
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var inner: some View {
        VStack(alignment: .leading, spacing: V3Metric.gap) {
            content()
        }
        .v3PagePadding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 状态胶囊条

/// 胶囊状态条容器（左对齐，内部自己放 Spacer 把操作区推到右边）。
struct V3StatusRail<Content: View>: View {
    @ViewBuilder var content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        HStack(spacing: 8) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// lead 胶囊：视图名，品牌底白字。
struct V3LeadPill: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(V3Color.brand, in: Capsule())
            .shadow(color: V3Color.brand.opacity(0.26), radius: 6, x: 0, y: 4)
    }
}

/// 数据胶囊：label + 可选等宽数字 + 可选状态点。
struct V3Pill: View {
    let text: String
    var count: String?
    var dot: Color?

    init(_ text: String, count: String? = nil, dot: Color? = nil) {
        self.text = text
        self.count = count
        self.dot = dot
    }

    var body: some View {
        HStack(spacing: 7) {
            if let dot {
                Circle().fill(dot).frame(width: 7, height: 7)
            }
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(V3Color.text2)
            if let count, !count.isEmpty {
                Text(count)
                    .font(V3Font.num(11))
                    .foregroundStyle(V3Color.text3)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(V3Color.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(V3Color.line, lineWidth: 1))
        .shadow(color: V3Color.shadowTask, radius: 4, x: 0, y: 2)
    }
}

// MARK: - 按钮

struct V3Button: View {
    enum Kind { case primary, secondary, ghost, mini }

    let title: String
    var systemName: String?
    var kind: Kind
    var action: () -> Void

    @State private var hovering = false

    init(_ title: String, systemName: String? = nil, kind: Kind = .primary, action: @escaping () -> Void) {
        self.title = title
        self.systemName = systemName
        self.kind = kind
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let systemName, !systemName.isEmpty {
                    Image(systemName: systemName)
                        .font(.system(size: kind == .mini ? 9 : 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: kind == .mini ? 11 : 13,
                                  weight: kind == .primary ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background {
                RoundedRectangle(cornerRadius: kind == .mini ? 7 : V3Metric.controlRadius, style: .continuous)
                    .fill(background)
            }
            .overlay {
                RoundedRectangle(cornerRadius: kind == .mini ? 7 : V3Metric.controlRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: kind == .primary ? 0 : 1)
            }
            .shadow(color: kind == .primary ? V3Color.brand.opacity(0.28) : .clear,
                    radius: 6, x: 0, y: 4)
            .offset(y: kind == .primary && hovering ? -1 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var height: CGFloat {
        switch kind {
        case .mini: return 24
        default: return 34
        }
    }

    private var horizontalPadding: CGFloat {
        switch kind {
        case .primary: return 16
        case .secondary: return 14
        case .ghost: return 8
        case .mini: return 9
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .secondary: return hovering ? V3Color.brand : V3Color.text
        case .ghost: return hovering ? V3Color.brand : V3Color.text2
        case .mini: return V3Color.text2
        }
    }

    private var background: Color {
        switch kind {
        case .primary: return hovering ? V3Color.brandHover : V3Color.brand
        case .secondary: return hovering ? V3Color.surface : Color.white.opacity(0.70)
        case .ghost: return hovering ? V3Color.brandSoft : .clear
        case .mini: return Color.white.opacity(0.80)
        }
    }

    private var borderColor: Color {
        switch kind {
        case .primary: return .clear
        default: return hovering ? V3Color.brandLine : V3Color.line
        }
    }
}

/// 顶栏 34×34 图标按钮（通知 / 刷新）。
struct V3IconButton: View {
    let systemName: String
    var badge: Int = 0
    var action: () -> Void

    @State private var hovering = false

    init(_ systemName: String, badge: Int = 0, action: @escaping () -> Void) {
        self.systemName = systemName
        self.badge = badge
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? V3Color.brand : V3Color.text2)
                .frame(width: 34, height: 34)
                .background {
                    RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .fill(hovering ? V3Color.surface : Color.white.opacity(0.60))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .strokeBorder(V3Color.line, lineWidth: 1)
                }
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Circle()
                            .fill(V3Color.danger)
                            .frame(width: 6, height: 6)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                            .offset(x: -5, y: 5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// 文字链接按钮（「查看全部 →」）。
struct V3LinkButton: View {
    let title: String
    var action: () -> Void
    @State private var hovering = false

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hovering ? V3Color.brandHover : V3Color.brand)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - 分段控件

struct V3SegmentedControl<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    init(options: [Value], selection: Binding<Value>, label: @escaping (Value) -> String) {
        self.options = options
        self._selection = selection
        self.label = label
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button {
                    selection = option
                } label: {
                    Text(label(option))
                        .font(.system(size: 12, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? V3Color.brand : V3Color.text3)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(on ? V3Color.surface : .clear)
                                .shadow(color: on ? dsHex(0x1F2650, 0.10) : .clear,
                                        radius: 2, x: 0, y: 1)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background {
            RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .fill(dsHex(0x1B2340, 0.05))
        }
    }
}

// MARK: - 标签 / 进度

struct V3Tag: View {
    enum Tone { case todo, doing, done, high, neutral, brand }

    let text: String
    var tone: Tone = .neutral

    init(_ text: String, tone: Tone = .neutral) {
        self.text = text
        self.tone = tone
    }

    var body: some View {
        Text(text)
            .font(V3Font.tag)
            .foregroundStyle(foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(background, in: RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous))
            .fixedSize(horizontal: true, vertical: false)
    }

    private var foreground: Color {
        switch tone {
        case .todo: return V3Color.warning
        case .doing: return V3Color.info
        case .done: return V3Color.success
        case .high: return V3Color.danger
        case .neutral: return V3Color.text2
        case .brand: return V3Color.brand
        }
    }

    private var background: Color {
        switch tone {
        case .todo: return V3Color.warningBg
        case .doing: return V3Color.infoBg
        case .done: return V3Color.successBg
        case .high: return V3Color.dangerBg
        case .neutral: return V3Color.neutralBg
        case .brand: return V3Color.brandSoft
        }
    }

    /// 业务状态 → v3 语义标签（待办=琥珀 / 进行中=蓝 / 已完成=绿 / 待评审=琥珀）。
    static func status(_ status: String) -> V3Tag {
        let tone: Tone
        switch status {
        case "进行中", "在岗", "已提交": tone = .doing
        case "已完成", "已通过", "已上线", "已归档": tone = .done
        case "待评审", "待审批", "待办", "请假": tone = .todo
        case "阻塞", "已暂停", "延误", "离职", "废弃任务": tone = .high
        default: tone = .neutral
        }
        return V3Tag(status, tone: tone)
    }

    static func priority(_ priority: String) -> V3Tag {
        switch priority {
        case "高": return V3Tag(priority, tone: .high)
        case "中": return V3Tag(priority, tone: .todo)
        default: return V3Tag(priority, tone: .neutral)
        }
    }
}

/// 4pt 高进度条（品牌色；`warm: true` 时用琥珀色，对应 .progress i.warm）。
struct V3ProgressBar: View {
    var value: Double
    var tint: Color = V3Color.brand

    init(value: Double, tint: Color = V3Color.brand) {
        self.value = max(0, min(1, value))
        self.tint = tint
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(dsHex(0x1B2340, 0.08))
                Capsule().fill(tint)
                    .frame(width: geo.size.width * CGFloat(value))
            }
        }
        .frame(height: 4)
    }
}

// MARK: - Toast

/// 右下角 220ms Toast（黑底白字；不改变页面布局）。
struct V3Toast: View {
    let text: String

    var body: some View {
        Text(text)
            .font(V3Font.label)
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(V3Color.text, in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
            .shadow(color: V3Color.shadowFloat, radius: 18, x: 0, y: 10)
    }
}

extension View {
    /// 右下角 Toast 浮层（message 非空时显示）。
    func v3Toast(_ message: Binding<String?>) -> some View {
        self.overlay(alignment: .bottomTrailing) {
            if let text = message.wrappedValue, !text.isEmpty {
                V3Toast(text: text)
                    .padding(.trailing, 28)
                    .padding(.bottom, 24)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
            }
        }
    }
}

/// 空态提示（design 的 .kempty：居中灰字两行）。
struct V3EmptyHint: View {
    let text: String
    var detail: String? = nil

    var body: some View {
        VStack(spacing: 3) {
            Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(V3Color.text3)
            if let detail {
                Text(detail).font(V3Font.caption).foregroundStyle(V3Color.text3.opacity(0.8))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .background {
            RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .foregroundStyle(V3Color.line)
        }
    }
}
