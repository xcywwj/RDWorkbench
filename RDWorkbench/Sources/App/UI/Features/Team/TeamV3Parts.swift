import SwiftUI

// v3「汇报与总结 / 会议纪要」页私有小部件：筛选 chip / 分区标题 / 信息块 / 字段格。
// 只被 TeamReportsView.swift 与 TeamMeetingsView.swift 使用，不进共享设计系统。

// MARK: - 筛选条

/// 筛选条按钮（对应设计稿 .filter-bar .btn-secondary：28pt 高 / 12pt 字 / 9pt 圆角）。
struct TeamFilterChip: View {
    let title: String
    var active: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active || hovering ? V3Color.brand : V3Color.text2)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background {
                    RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .fill(active ? V3Color.brand.opacity(0.10) : Color.white.opacity(0.70))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                        .strokeBorder(active ? V3Color.brand.opacity(0.30) : V3Color.line, lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - 详情分区

/// 分区标题：左侧 3pt 品牌竖条 + 13pt semibold（对应设计稿 .detail-sec h4）。
struct TeamSectionHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(V3Color.brand)
                .frame(width: 3, height: 13)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(V3Color.text)
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension TeamSectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

/// 资料 label + 值单元格（对应设计稿 .detail-grid .kv）。
struct TeamFieldCell<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(V3Color.text3)
                .lineLimit(1)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 详情信息块（对应设计稿 .detail-sec .box：白 60% 底 / 1px line / 12pt 圆角 / 13pt 行高 1.7）。
struct TeamBox<Content: View>: View {
    var fill: Color = Color.white.opacity(0.60)
    var stroke: Color = V3Color.line
    var padH: CGFloat = 14
    var padV: CGFloat = 12
    let content: Content

    init(fill: Color = Color.white.opacity(0.60),
         stroke: Color = V3Color.line,
         padH: CGFloat = 14,
         padV: CGFloat = 12,
         @ViewBuilder content: () -> Content) {
        self.fill = fill
        self.stroke = stroke
        self.padH = padH
        self.padV = padV
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, padH)
            .padding(.vertical, padV)
            .background(fill, in: RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 1)
            }
    }
}

/// 灰底小提示（对应设计稿 .ai-note）。
struct TeamNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(V3Font.caption)
            .foregroundStyle(V3Color.text3)
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(V3Color.neutralBg, in: RoundedRectangle(cornerRadius: V3Metric.tagRadius, style: .continuous))
    }
}

// MARK: - 输入框

/// 资料格里「看起来像值、点进去能改」的裸输入框。
private struct TeamPlainFieldModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(V3Font.labelStrong)
            .foregroundStyle(V3Color.text)
            .padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func teamPlainField() -> some View {
        modifier(TeamPlainFieldModifier())
    }
}

// MARK: - 日期短格式

enum TeamDateText {
    /// "2026-12-18 20:30" → "12-18 20:30"；"2026-12-18" → "12-18"。
    static func short(_ s: String, withTime: Bool) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 10 else { return t }
        let short = String(t.dropFirst(5))
        if withTime { return short }
        return String(short.prefix(5))
    }

    /// "2026-12-18 20:30" → "18"（列表头像里的日）。
    static func day(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = t.split(separator: " ")
        let datePart = parts.first.map(String.init) ?? t
        let segs = datePart.split(separator: "-")
        if segs.count >= 3 {
            let d = String(segs[2]).trimmingCharacters(in: CharacterSet(charactersIn: "0123456789").inverted)
            let n = Int(d) ?? 0
            return n > 0 ? "\(n)" : String(segs[2].prefix(2))
        }
        return String(t.prefix(2))
    }
}
