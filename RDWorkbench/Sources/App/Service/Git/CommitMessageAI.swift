import Foundation

// MARK: - 提交信息生成
//
// 用当前配置的模型，把「分支 + 变更文件 + diff 片段」压成一条可用的提交信息。
// 归属 ai_runs（agent 名称「提交信息助手」），和其它 AI 入口一样可在历史里回看；
// 但这里不依赖 agents 表里的 slug：没配过 Agent 的机器也要能用。
//
// 维护注意：模型偶尔会带 ``` 代码块或「提交信息：」前缀，clean() 负责清掉；
// diff 必须截断，否则一次大改动的 token 会把上下文顶满。

enum CommitMessageAI {

    static let systemPrompt = """
    你是 Git 提交信息助手。根据用户给出的分支、变更文件清单与 diff，写一条可以直接使用的提交信息。
    要求：
    1. 第一行是简短主题（不超过 60 个字符），用中文，动词开头，说明「做了什么」；
    2. 如有必要，空一行后写 2–4 条要点，每条以「- 」开头，说明改动范围与原因；
    3. 不要输出解释、不要用代码块、不要加「提交信息：」这类前缀，只输出提交信息本身；
    4. 不要编造 diff 里没有的内容。
    """

    /// 纯函数：清理模型输出（去代码块、去前缀、压空行、限长）
    static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            var lines = text.components(separatedBy: "\n")
            if !lines.isEmpty { lines.removeFirst() }
            if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                lines.removeLast()
            }
            text = lines.joined(separator: "\n")
        }
        text = text.replacingOccurrences(of: "```", with: "")
        for prefix in ["提交信息：", "提交信息:", "Commit message:", "commit message:", "提交说明："] {
            if text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
            }
        }
        let lines = text.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .whitespaces) }
        var cleaned: [String] = []
        var blank = false
        for line in lines {
            if line.isEmpty {
                if !blank { cleaned.append("") }
                blank = true
            } else {
                cleaned.append(line)
                blank = false
            }
        }
        while cleaned.first == "" { cleaned.removeFirst() }
        while cleaned.last == "" { cleaned.removeLast() }
        return String(cleaned.joined(separator: "\n").prefix(4000))
    }

    /// 生成提交信息。调用方须在主线程（AgentRunner.record 是 @MainActor）。
    @MainActor
    static func generate(branch: String, entries: [LocalGitStatusEntry], diff: String,
                         store: Store) async throws -> String {
        let files = entries.map { "- \($0.kindLabel)：\($0.displayName)" }.joined(separator: "\n")
        let trimmed = String(diff.prefix(12_000))
        let user = """
        当前分支：\(branch)
        变更文件（共 \(entries.count) 个）：
        \(files)

        diff：
        \(trimmed.isEmpty ? "（二进制文件或无文本 diff，请只根据文件名概括）" : trimmed)
        """
        let started = Date()
        let res = try await AIClient.chat(system: systemPrompt, user: user,
                                          maxTokens: 500, temperature: 0.2)
        let cleaned = clean(res.content)
        AgentRunner.record(slug: "git-commit-msg", store: store,
                           input: String(user.prefix(600)), output: cleaned,
                           tokens: res.totalTokens, duration: Date().timeIntervalSince(started),
                           model: res.model, name: "提交信息助手")
        return cleaned
    }
}
