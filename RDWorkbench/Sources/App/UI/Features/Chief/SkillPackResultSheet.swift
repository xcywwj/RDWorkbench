// 技能包导入结果明细（sheet）：新增 / 更新 / 合并 / 跳过 / 被丢弃的越权动作逐条列出。
//
// 分层：UI/Features/Chief 的弹层，纯展示 SkillPackResult；数据由 SkillPack.importPack 产出。
// 维护注意：字段与 SkillPackResult 一一对应，改结果结构时这张卡要一起改；
// 「提示 warnings」是导入成功但需要用户知道的事（比如绑定模板本机不存在已取消绑定），不是失败。

import SwiftUI

struct SkillPackResultSheet: View {
    let result: SkillPackResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                DSIconTile(systemName: result.hasProblems ? "exclamationmark.triangle" : "shippingbox",
                           tint: result.hasProblems ? DSColor.warningText : DSColor.primary,
                           soft: result.hasProblems ? DSColor.warningSoft : DSColor.primarySoft,
                           size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("技能包导入结果")
                        .font(DSFont.h3)
                        .foregroundStyle(DSColor.text)
                    Text("manifest 格式 v\(result.manifestVersion) · " + result.summary)
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textTertiary)
                }
                Spacer(minLength: 0)
                Button("关闭") { dismiss() }
                    .buttonStyle(.dsSecondary)
            }
            .padding(16)
            Divider().overlay(DSColor.divider)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    DSCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            countRow("新增技能", result.added,
                                     result.added > 0 ? DSColor.successText : DSColor.textMuted)
                            countRow("更新技能（同名覆盖）", result.updated,
                                     result.updated > 0 ? DSColor.primary : DSColor.textMuted)
                            countRow("包内同名合并", result.merged,
                                     result.merged > 0 ? DSColor.primary : DSColor.textMuted)
                            countRow("跳过条目", result.skipped,
                                     result.skipped > 0 ? DSColor.warningText : DSColor.textMuted)
                            countRow("丢弃的越权动作", result.rejectedTools.count,
                                     result.rejectedTools.isEmpty ? DSColor.textMuted : DSColor.dangerText)
                            countRow("提示（不影响导入）", result.warnings.count,
                                     result.warnings.isEmpty ? DSColor.textMuted : DSColor.infoText)
                        }
                    }

                    if !result.rejectedTools.isEmpty {
                        DSCard(padding: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("越权动作已丢弃")
                                    .font(DSFont.bodyStrong)
                                    .foregroundStyle(DSColor.dangerText)
                                ForEach(Array(result.rejectedTools.enumerated()), id: \.offset) { _, item in
                                    Text("- " + item)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(DSColor.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Text("技能只能调用只读动作（收邮件 / 读邮件 / 服务器巡检 / 页面导航 / 跑任务模板），写入类操作永远不在白名单里，导入时被直接丢弃。")
                                    .font(.system(size: 10))
                                    .foregroundStyle(DSColor.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 2)
                            }
                        }
                    }

                    if !result.warnings.isEmpty {
                        DSCard(padding: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("提示（已导入，但需要你看一眼）")
                                    .font(DSFont.bodyStrong)
                                    .foregroundStyle(DSColor.infoText)
                                ForEach(Array(result.warnings.enumerated()), id: \.offset) { _, item in
                                    Text("- " + item)
                                        .font(DSFont.caption)
                                        .foregroundStyle(DSColor.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }

                    if !result.errors.isEmpty {
                        DSCard(padding: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("跳过的条目与问题")
                                    .font(DSFont.bodyStrong)
                                    .foregroundStyle(DSColor.warningText)
                                ForEach(Array(result.errors.enumerated()), id: \.offset) { _, item in
                                    Text("- " + item)
                                        .font(DSFont.caption)
                                        .foregroundStyle(DSColor.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }

                    if !result.hasProblems {
                        EmptyHint(text: "全部技能都已导入，没有越权动作。", icon: "checkmark.seal")
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 560, height: 480)
        .background(DSColor.bg)
    }

    private func countRow(_ title: String, _ n: Int, _ tint: Color) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textSecondary)
            Spacer(minLength: 0)
            Text("\(n)")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
        }
    }
}
