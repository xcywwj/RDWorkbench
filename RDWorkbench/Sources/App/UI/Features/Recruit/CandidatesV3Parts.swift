import SwiftUI

// v3「简历管理」页私有小部件：筛选条 chip / 分区标题 / 资料字段 / 信息块 / 候选人列表行。
// 只被 CandidatesView.swift 与 CandidatesDetailPane.swift 使用，不进共享设计系统。
// 命名统一带 Recruit 前缀，避免与其它页面各自的私有部件在同一个模块里重名。

// MARK: - 筛选条

/// 筛选条按钮（对应设计稿 .filter-bar .btn-secondary：28pt 高 / 12pt 字 / 9pt 圆角）。
struct RecruitFilterChip: View {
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

/// 筛选条下拉触发器（「方向 · 全部 ▾」/「岗位 · 全部 ▾」），28pt 高，与筛选 chip 同款外观。
struct RecruitMenuChip: View {
    let label: String
    let value: String
    var active: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text("\(label) · \(value)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(hovering ? V3Color.brand : V3Color.text2)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(V3Color.text3)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .fill(Color.white.opacity(0.70))
            }
            .overlay {
                RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .strokeBorder(active ? V3Color.line : V3Color.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - 详情分区

/// 详情分区标题：左侧 3pt 品牌竖条 + 13pt semibold（对应设计稿 .detail-sec h4）。
struct RecruitSectionHeader<Trailing: View>: View {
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

extension RecruitSectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

/// 资料 label + 值单元格（对应设计稿 .detail-grid .kv）。
struct RecruitFieldCell<Content: View>: View {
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
struct RecruitBox<Content: View>: View {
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

/// 灰底小提示（对应设计稿 .ai-note：12pt text3 / 4% 深底 / 6pt 圆角 / 8×10 内边距）。
struct RecruitNote: View {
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

/// 资料格里「看起来像值、点进去能改」的裸输入框（v3 详情字段）。
private struct RecruitPlainFieldModifier: ViewModifier {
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
    func recruitPlainField() -> some View {
        modifier(RecruitPlainFieldModifier())
    }
}

// MARK: - 候选人列表行

/// 左侧候选人行：32pt 头像 + 姓名/状态标签 + 「岗位 · 年限 · 来源 · 附件」摘要 + 星级。
struct CandidateListRow: View {
    let candidate: Candidate
    let isSelected: Bool
    let attachmentCount: Int

    @State private var hovering = false

    private var displayName: String {
        candidate.name.trimmingCharacters(in: .whitespaces).isEmpty ? "未命名" : candidate.name
    }

    private var initial: String {
        String(displayName.prefix(1))
    }

    private var subline: String {
        var parts: [String] = []
        let pos = candidate.position.trimmingCharacters(in: .whitespaces)
        if !pos.isEmpty { parts.append(pos) }
        let years = candidate.years.trimmingCharacters(in: .whitespaces)
        if !years.isEmpty { parts.append("\(years) 年经验") }
        let src = candidate.source.trimmingCharacters(in: .whitespaces)
        if !src.isEmpty { parts.append(src) }
        if attachmentCount > 0 { parts.append("\(attachmentCount) 个附件") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(initial)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(V3Color.brand)
                .frame(width: 32, height: 32)
                .background(V3Color.brand.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(V3Color.text)
                        .lineLimit(1)
                    V3Tag(candidate.status, tone: CandidatesView.v3TagTone(candidate.status))
                    Spacer(minLength: 0)
                }
                HStack(spacing: 4) {
                    if !subline.isEmpty {
                        Text(subline)
                            .font(.system(size: 10.5))
                            .foregroundStyle(V3Color.text3)
                            .lineLimit(1)
                    }
                    if candidate.rating > 0 {
                        Text(String(repeating: "★", count: candidate.rating))
                            .font(.system(size: 11))
                            .foregroundStyle(V3Color.warning)
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .fill(isSelected ? V3Color.surface : (hovering ? Color.white.opacity(0.75) : Color.clear))
                .shadow(color: isSelected ? V3Color.shadowTask : .clear, radius: 4, x: 0, y: 2)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
