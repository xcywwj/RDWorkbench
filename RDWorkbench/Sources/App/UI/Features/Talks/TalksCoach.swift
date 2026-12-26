import SwiftUI

// 谈话的「动作 + AI」：新建 / 切换 / 保存草稿，以及沟通方案生成、沟通点解析、复盘与沟通教练。
// 数据来源：Store.talks / members（历史沟通取最近两条），AI 走 AgentRunner（talk-prep / talk-review / talk-coach）。
// 维护注意：方案里的沟通点用 parsePoints 从 Markdown 里抠，解析失败不阻塞流程；
//          切换记录前先 commitDraftIfDirty 落库，AI 结果即使没点保存也不会丢。

extension TalksView {

    // MARK: 动作

    func newDraft() {
        isNew = true
        selectedId = 0
        draftMemberId = store.members.first?.id ?? 0
        draftDate = DateUtil.now()
        draftPlace = ""
        draftCategory = "工作状态"
        draftMood = "平稳"
        draftParticipants = ""
        draftSummary = ""
        draftAdvice = ""
        adviceEditing = false
        summaryEditing = true
        draftGoal = ""
        draftPlan = ""
        draftPoints = []
        draftResult = ""
        draftStatus = "待沟通"   // 新建默认「待沟通」：先准备，谈完再复盘
        planHint = ""
        reviewHint = ""
        transcriber.reset()
        aiHint = ""
    }

    func syncDraft(_ t: TalkItem) {
        draftMemberId = t.memberId
        draftDate = t.talkDate
        draftPlace = t.place
        draftCategory = t.category
        draftMood = t.mood
        draftParticipants = t.participants
        draftSummary = t.summary
        draftAdvice = t.advice
        draftGoal = t.goal
        draftPlan = t.plan
        draftPoints = t.pointList
        draftResult = t.result
        draftStatus = t.status.isEmpty ? "已沟通" : t.status
        planHint = ""
        reviewHint = ""
        adviceEditing = false
        summaryEditing = t.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        transcriber.reset()
        aiHint = ""
    }

    func saveDraft(silent: Bool = false) {
        var t = selected ?? TalkItem()
        t.memberId = draftMemberId
        t.talkDate = draftDate
        t.place = draftPlace
        t.category = draftCategory
        t.mood = draftMood
        t.participants = draftParticipants
        t.summary = draftSummary
        t.advice = draftAdvice
        t.goal = draftGoal
        t.plan = draftPlan
        t.points = TalkPoint.encode(draftPoints.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty })
        t.result = draftResult
        t.status = draftStatus
        let id = store.saveTalk(t)
        selectedId = id          // 直接用在库里刚写入的 id，避免按日期排序后跳错记录
        isNew = false
        if !silent { aiHint = "✅ 已保存" }
    }

    /// v3 表单的「取消」：丢弃未保存的草稿改动，回到库里已存的记录。
    func cancelDraft() {
        if let t = selected {
            syncDraft(t)
        } else {
            isNew = false
            if let first = store.talks.first {
                selectedId = first.id
                syncDraft(first)
            }
        }
    }

    /// 切换记录 / 新建前自动落库：AI 生成的方案与复盘没手动保存也不丢
    func commitDraftIfDirty() {
        if let t = selected {
            let dirty = t.memberId != draftMemberId || t.talkDate != draftDate
                || t.place != draftPlace || t.category != draftCategory
                || t.mood != draftMood || t.participants != draftParticipants
                || t.summary != draftSummary || t.advice != draftAdvice
                || t.goal != draftGoal || t.plan != draftPlan || t.result != draftResult
                || t.status != draftStatus
                || t.points != TalkPoint.encode(draftPoints.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty })
            if dirty { saveDraft(silent: true) }
        } else if isNew {
            // 新草稿没存过：内容全空就跳过，避免切一圈留下空记录
            let empty = draftPlace.isEmpty && draftSummary.isEmpty && draftAdvice.isEmpty
                && draftParticipants.isEmpty && draftGoal.isEmpty
            if !empty { saveDraft(silent: true) }
        }
    }

    // MARK: 沟通准备 → 复盘

    /// 「常见由头」点一下插到目的开头，省得每次从零写
    func insertGoal(_ tag: String) {
        let s = draftGoal.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains(tag) { return }
        draftGoal = s.isEmpty ? "关于\(tag)：" : "关于\(tag)：\n" + s
    }

    func togglePoint(_ idx: Int) {
        guard idx < draftPoints.count else { return }
        draftPoints[idx].done.toggle()
        if selected != nil { saveDraft(silent: true) }   // 现场勾选立即落库，不怕切走
    }

    /// 从方案里抠出 `- [ ] 沟通点：xxx` 清单
    static func parsePoints(_ md: String) -> [TalkPoint] {
        var out: [TalkPoint] = []
        var inSection = false
        let headers = ["本次目标", "沟通点", "开场", "关键提问", "成效判断", "风险提醒"]
        for raw in md.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let plain = line
                .replacingOccurrences(of: "*", with: "")
                .replacingOccurrences(of: "#", with: "")
                .trimmingCharacters(in: .whitespaces)
            // 小节标题：命中已知标题且足够短
            if plain.count <= 24, headers.contains(where: { plain.contains($0) }) {
                inSection = plain.contains("沟通点")
                continue
            }
            guard inSection else { continue }
            var content: String?
            if let r = line.range(of: #"^[-*]\s*\[[ xX]\]\s*"#, options: .regularExpression) {
                content = String(line[r.upperBound...])
            } else if let r = line.range(of: #"^[-*]\s+"#, options: .regularExpression) {
                content = String(line[r.upperBound...])
            } else if let r = line.range(of: #"^\d+[\.、)]\s*"#, options: .regularExpression) {
                content = String(line[r.upperBound...])
            }
            guard var text = content else { continue }
            text = text
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "沟通点：", with: "")
                .replacingOccurrences(of: "沟通点:", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { out.append(TalkPoint(text: text)) }
        }
        return out
    }

    /// 沟通前：按目的生成 目标 / 沟通点 / 开场话术 / 成效判断
    func preparePlan() async {
        let goal = draftGoal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty else {
            planHint = "先写清这次为什么谈"
            return
        }
        planBusy = true
        planHint = "正在准备沟通方案…"
        let member = store.members.first { $0.id == draftMemberId }?.name ?? "未关联成员"
        let history = store.talks
            .filter { $0.memberId == draftMemberId && $0.id != selectedId && !$0.summary.isEmpty }
            .prefix(2)
            .map { h in
                "【\(h.talkDate)】目的：\(h.goal)\n摘要：\(String(h.summary.prefix(400)))\n复盘：\(String(h.result.prefix(300)))"
            }
            .joined(separator: "\n\n")
        let context = """
        沟通对象：\(member)
        计划时间：\(draftDate)
        沟通类型：\(draftCategory)
        本次沟通目的 / 由头：
        \(goal)

        历史沟通：
        \(history.isEmpty ? "（无历史记录）" : history)
        """
        do {
            let outcome = try await AgentRunner.streamInto(slug: "talk-prep", context: context,
                                                           input: draftParticipants, store: store,
                                                           onText: { partial in draftPlan = partial })
            planBusy = false
            let parsed = Self.parsePoints(draftPlan)
            if !parsed.isEmpty {
                let existing = Set(draftPoints.map { $0.text })
                let fresh = parsed.filter { !existing.contains($0.text) }
                if !fresh.isEmpty { draftPoints.append(contentsOf: fresh) }
            }
            planHint = "✅ 方案已生成（\(String(format: "%.1f", outcome.duration))s）"
                + (parsed.isEmpty ? "，沟通点没解析出来，可手动加" : "，已提取 \(parsed.count) 个沟通点")
            saveDraft(silent: true)
        } catch {
            planBusy = false
            planHint = "生成失败：\(error.localizedDescription)"
        }
    }

    /// 谈完：对照事前沟通点判断成效，并给下一步与下次沟通建议
    func doReview() async {
        let summary = draftSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty || !draftPoints.isEmpty else {
            reviewHint = "先记录谈话内容或勾选沟通点，再复盘"
            return
        }
        reviewBusy = true
        reviewHint = "正在对照事前目标复盘…"
        let member = store.members.first { $0.id == draftMemberId }?.name ?? "未关联成员"
        let pointsText = draftPoints.isEmpty
            ? "（没有预设沟通点）"
            : draftPoints.map { "- [\($0.done ? "x" : " ")] \($0.text)" }.joined(separator: "\n")
        let context = """
        沟通对象：\(member)
        沟通时间：\(draftDate)
        本次沟通目的：
        \(draftGoal.isEmpty ? "（未填写）" : draftGoal)

        事前沟通点与现场确认情况（[x] 表示已确认）：
        \(pointsText)

        事前方案（摘要）：
        \(draftPlan.isEmpty ? "（无）" : String(draftPlan.prefix(2000)))

        实际谈话摘要：
        \(summary.isEmpty ? "（未记录，仅依据沟通点勾选判断）" : summary)
        """
        do {
            let outcome = try await AgentRunner.streamInto(slug: "talk-review", context: context,
                                                           input: draftParticipants, store: store,
                                                           onText: { partial in draftResult = partial })
            reviewBusy = false
            reviewHint = "✅ 复盘完成（\(String(format: "%.1f", outcome.duration))s）"
            saveDraft(silent: true)
        } catch {
            reviewBusy = false
            reviewHint = "复盘失败：\(error.localizedDescription)"
        }
    }

    /// 调用「沟通教练」Agent：依据谈话摘要生成情绪判断与后续建议
    func aiCoach() async {
        aiBusy = true
        adviceEditing = false   // 生成结果按 Markdown 渲染展示
        aiHint = "正在调用沟通教练 Agent…"
        let member = store.members.first { $0.id == draftMemberId }?.name ?? "未关联成员"
        let context = """
        成员：\(member)
        谈话时间：\(draftDate)
        谈话类型：\(draftCategory)
        当前情绪标注：\(draftMood)
        谈话摘要：
        \(draftSummary.isEmpty ? "（摘要为空，请先填写或使用录音转写）" : draftSummary)
        """
        do {
            let outcome = try await AgentRunner.streamInto(slug: "talk-coach", context: context,
                                                           input: draftParticipants, store: store,
                                                           onText: { partial in draftAdvice = partial })
            aiHint = "✅ 已生成（\(String(format: "%.1f", outcome.duration))s），请核对后保存"
            aiBusy = false
        } catch {
            aiHint = "运行失败：\(error.localizedDescription)"
            aiBusy = false
        }
    }
}
