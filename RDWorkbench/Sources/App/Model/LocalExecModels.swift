// 本地能力（终端 / Python / 文件 / 网页）的执行审计日志。
//
// 为什么单独一张表：AI 一旦能动本机，就必须能回答「它刚才到底跑了什么」。
// 每次执行都写一条（动作、目标、退出码、耗时、输出摘要、来源），设置页展示最近记录。
// 只存摘要（输出截断 400 字），完整内容在对话/技能结果里，不在这里重复存。
//
import Foundation

struct LocalExecLog: Identifiable, Hashable {
    var id: Int64 = 0
    /// 动作 kind：read_file / list_dir / fetch_url / run_command / run_python / write_file
    var kind: String = ""
    /// 执行目标：命令、路径或 URL（截断后存）
    var target: String = ""
    /// 1 = 成功（退出码 0 / 写入成功），0 = 失败
    var ok: Int = 0
    var exitCode: Int = 0
    var duration: Double = 0
    /// 输出摘要（最多 400 字）
    var outputPreview: String = ""
    /// 来源：chat（对话确认卡）/ skill（技能执行）
    var source: String = ""
    var createdAt: String = ""
}
