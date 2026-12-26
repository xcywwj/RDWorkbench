import SwiftUI

// 表单原子：所有「标签 + 控件」的表单行都从这里取，项目弹窗、设置页、团队/招聘详情共用。
// 数据来源：调用方给 Binding 或任意 ViewBuilder，本文件不碰 Store，也不做校验。
// 维护注意：FormRow 的左侧标签列宽固定 86pt，是全站表单的对齐基准；
//          要调宽度只改这里，别在页面里单独 frame 覆盖，否则同一弹窗里的行会参差。
//          这些类型原先散落在 ProjectsView / SettingsView 里重复定义，已收敛到本文件之后，
//          调用方写法保持不变（同名同签名），不要再复制回业务文件。

/// 横向表单行：左边固定宽度标签，右边控件吃掉剩余宽度（单行输入的最佳默认）
struct FormRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    init(_ label: String, content: () -> Content) { self.label = label; self.content = content() }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(DSFont.captionStrong)
                .foregroundStyle(DSColor.textSecondary)
                .frame(width: 86, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 纵向表单行：标签在上、控件占满一行。多行输入和标签较长的字段用它，
/// 否则标签会挤压控件，长文案还会换行顶到控件前面。
struct FormRowVertical<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    init(_ label: String, content: () -> Content) { self.label = label; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            FieldLabel(text: label)
            content.frame(maxWidth: .infinity)
        }
    }
}

/// 小图标 + 说明文字：卡片底部那类次要信息（负责人、任务完成数）用，
/// 颜色统一走 textMuted，比正文弱一档。
struct LabelText: View {
    let icon: String
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text)
        }
        .foregroundStyle(DSColor.textMuted)
    }
}

/// 只读信息行：左标签 + 右值，常用于数据库路径、连接状态这类「看一眼」的字段。
/// 值用等宽字体并允许选中复制——路径、密钥指纹这类内容用户经常要拷走。
struct InfoRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textMuted)
                .frame(width: 168, alignment: .leading)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(DSColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.vertical, 7)
    }
}
