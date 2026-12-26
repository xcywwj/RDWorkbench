import SwiftUI

// 页面原子：区块标题、卡内空状态、多选芯片这类「每个列表页都要有」的小件。
// 数据来源：纯展示，标题/文案/选中态都由调用方传入，本文件不依赖 Store。
// 维护注意：SectionHeader 底部留白 10pt 是卡片里「标题 → 内容」的固定节奏，
//          EmptyHint 的纵向 12pt 同理；这两处会同时影响首页、邮件、Git、运维等所有卡片，
//          改之前先想清楚，不要为了某一个页面单独加 padding。
//          ChipItem 只是 FlowChipList 的轻量数据载体，不是数据库模型，别往里塞业务字段。

/// 卡片/列表区块标题：标题 + 可选数量徽标（数量为 0 时不显示徽标）
struct SectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(DSFont.h3)
                .foregroundStyle(DSColor.text)
            if count > 0 {
                Text("\(count)")
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textMuted)
                    .padding(.horizontal, 6)
                    .frame(height: 17)
                    .background(DSColor.divider)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 10)
    }
}

/// 卡内空状态：一行灰字 + 图标。卡片空间小，不用整页的 DSEmptyState（那个带大图标要竖向留白）
struct EmptyHint: View {
    var text: String
    var icon: String = "tray"

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(DSColor.textTertiary)
            Text(text)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textTertiary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }
}

/// 多选芯片的数据载体：id 用来和选中集合比对，name 是显示文案。
/// 只用于 FlowChipList 这类「从一堆候选里勾几个」的轻量列表。
struct ChipItem: Identifiable {
    let id: Int64
    let name: String
}

/// 多选芯片流式列表：自适应列宽把候选铺开，点一下切换选中。
/// 项目关联仓库等多选场景复用；选中集合由调用方持有，本组件无状态。
struct FlowChipList: View {
    let all: [ChipItem]
    let selected: [Int64]
    let toggle: (Int64) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(all) { item in
                let active = selected.contains(item.id)
                Button { toggle(item.id) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 10))
                        Text(item.name)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(DSFont.caption)
                    .foregroundStyle(active ? DSColor.primary : DSColor.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: DSRadius.tag + 2, style: .continuous)
                            .fill(active ? DSColor.primarySoft : DSColor.surfaceAlt))
                    .overlay(
                        RoundedRectangle(cornerRadius: DSRadius.tag + 2, style: .continuous)
                            .stroke(active ? DSColor.primaryBorder : DSColor.borderSoft, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
