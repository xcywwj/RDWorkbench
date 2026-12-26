// 本机动作的「动作 → LocalExec」调度层。
//
// 为什么单独一个文件：LocalExec 只做「怎么跑」，这里负责「模型给的动作参数怎么落到具体能力上」
// 以及统一写审计日志。SkillRunner / AgentEngine / 确认卡执行器都调这里，避免三处各写一套参数名。
//
// 分层：Service/Ops，依赖 LocalExec（执行）与 Store（审计日志），不认识 UI。
// 安全边界：本文件不判断「该不该执行」（总开关、确认流程、技能授权都在调用方），
// 只负责执行并留痕；唯一例外是参数缺失/非法时直接返回错误，不去猜。

import Foundation

extension LocalExec {

    /// 按一个 ChiefAction 执行本机动作，返回给模型/用户看的文本
    static func performAction(_ a: ChiefAction, store: Store, source: String) async -> String {
        let args = a.args
        let result: LocalExecResult
        let target: String
        let started = Date()

        switch a.kind {
        case "read_file":
            let path = (args["path"] ?? "").trimmingCharacters(in: .whitespaces)
            guard !path.isEmpty else { return "❌ 缺少路径参数 path" }
            target = path
            result = readFile(path)
        case "list_dir":
            let path = (args["path"] ?? "").trimmingCharacters(in: .whitespaces)
            target = path.isEmpty ? "~" : path
            result = listDir(path.isEmpty ? "~" : path)
        case "fetch_url":
            let url = (args["url"] ?? "").trimmingCharacters(in: .whitespaces)
            guard !url.isEmpty else { return "❌ 缺少链接参数 url" }
            target = url
            result = await fetchURL(url)
        case "run_command":
            let command = (args["command"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty else { return "❌ 缺少命令参数 command" }
            target = String(command.prefix(80))
            result = await runShell(command)
        case "run_python":
            let code = args["code"] ?? ""
            guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return "❌ 缺少 Python 代码参数 code"
            }
            target = "python3"
            result = await runPython(code)
        case "write_file":
            let path = (args["path"] ?? "").trimmingCharacters(in: .whitespaces)
            guard !path.isEmpty else { return "❌ 缺少路径参数 path" }
            let content = args["content"] ?? ""
            let appendRaw = (args["append"] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            let append = ["true", "1", "yes", "追加"].contains(appendRaw)
            target = path
            result = writeFile(path, content: content, append: append)
        default:
            return "❌ 不是本机动作：\(a.kind)"
        }

        // 审计：动作、目标、退出码、耗时、输出摘要、来源（chat / skill / confirm）
        store.addLocalExecLog(kind: a.kind, target: target, result: result, source: source)
        _ = started
        return result.error.isEmpty ? result.text : "❌ " + result.error
    }
}
