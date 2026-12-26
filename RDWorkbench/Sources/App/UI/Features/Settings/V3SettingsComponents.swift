import SwiftUI

// v3 设置页共用的小控件：`.set-row` 行、38×21 开关、时间范围输入框。
// 尺寸/字阶对照 /tmp/v3_pages/sub.css 的 /* P13 设置 */ 段：
//   .settings{padding:8px 18px 18px} / .set-row{padding:16px 0;gap:16px;border-bottom:1px solid line}
//   .set-row .st{13px;650} / .sd{12px;text-3;margin-top:4px;line-height:1.6;max-width:720px}
//   .switch{38×21;knob 15} / .time-range span{padding:6px 10px;border-radius:9px;background:rgba(255,255,255,.8)}
// 仅设置目录使用（新文件，不改共享设计系统）。

struct V3SetRow<Trailing: View>: View {
    let title: String
    var systemName: String?
    var desc: String
    var note: String?
    var noteOK: Bool
    var divider: Bool
    let trailing: () -> Trailing

    init(_ title: String,
         systemName: String? = nil,
         desc: String = "",
         note: String? = nil,
         noteOK: Bool = true,
         divider: Bool = true,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.systemName = systemName
        self.desc = desc
        self.note = note
        self.noteOK = noteOK
        self.divider = divider
        self.trailing = trailing
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                if let systemName {
                    Image(systemName: systemName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(V3Color.brand)
                        .frame(width: 32, height: 32)
                        .background(V3Color.brandSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(V3Color.text)
                    if !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: 12))
                            .foregroundStyle(V3Color.text3)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 720, alignment: .leading)
                    }
                    if let note, !note.isEmpty {
                        Text(note)
                            .font(.system(size: 12))
                            .foregroundStyle(noteOK ? V3Color.text3 : V3Color.warning)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 720, alignment: .leading)
                    }
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.vertical, 16)
            if divider {
                Rectangle().fill(V3Color.line).frame(height: 1)
            }
        }
    }
}

/// `.switch`：38×21 胶囊，15pt 白色圆钮；开 = 品牌底，关 = 18% 墨色底。
struct V3SetSwitch: View {
    @Binding var isOn: Bool
    var enabled: Bool = true

    init(isOn: Binding<Bool>, enabled: Bool = true) {
        self._isOn = isOn
        self.enabled = enabled
    }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? V3Color.brand : dsHex(0x1B2340, 0.18))
                    .frame(width: 38, height: 21)
                Circle()
                    .fill(Color.white)
                    .frame(width: 15, height: 15)
                    .padding(3)
                    .shadow(color: dsHex(0x1B2340, 0.14), radius: 1, x: 0, y: 1)
            }
            .frame(width: 38, height: 21)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .animation(.easeInOut(duration: 0.14), value: isOn)
        .accessibilityLabel(isOn ? "已开启" : "已关闭")
    }
}

/// v3 设置分卡：玻璃面板 + 50pt 头（18 semibold 标题 + 12pt 副题）+ 18 内边距内容。
/// 对应设计稿 `.panel > .panel-head + 内容`；设置子卡统一用这个壳。
struct V3SettingsCard<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: () -> Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    var body: some View {
        V3Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                V3PanelHeader(title, subtitle: subtitle)
                VStack(alignment: .leading, spacing: 12) {
                    content()
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 18)
            }
        }
    }
}

/// v3 只读信息行：左标签（12 text3，168 宽）+ 右等宽值（12 text2，可选中复制）。
struct V3InfoRow: View {
    let label: String
    let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text3)
                .frame(width: 168, alignment: .leading)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(V3Color.text2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.vertical, 8)
    }
}

/// `.time-range span`：等宽时间输入框（默认 32 高、白 80% 底、1px line 描边、9pt 圆角）。
struct V3SettingTimeField: View {
    @Binding var text: String
    var enabled: Bool = true
    var onCommit: (() -> Void)? = nil

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(V3Font.num(12, .regular))
            .foregroundStyle(V3Color.text)
            .multilineTextAlignment(.center)
            .frame(width: 56, height: 32)
            .background(Color.white.opacity(0.8),
                        in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                    .strokeBorder(V3Color.line, lineWidth: 1)
            }
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.5)
            .onSubmit { onCommit?() }
    }
}
