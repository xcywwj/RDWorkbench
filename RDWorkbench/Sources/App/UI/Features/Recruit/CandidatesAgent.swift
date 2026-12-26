import SwiftUI

// 候选人的「动作 + AI」：建档保存、附件导入解析、岗位关联、AI 初筛、面试问题生成与面试复盘。
// 数据来源：Store（candidates / jobs / qa）与 DB.meta（问题草稿），AI 走 AgentRunner（resume-screen 等）。
// 维护注意：面试问答按「简历 × 岗位」隔离，切岗位 / 切简历都会重新 loadQA，草稿键见 qDraftKey；
//          生成是流式的，回调里整体替换文本，不要和已有内容拼接。拆文件后成员改为 internal。

extension CandidatesView {

    // MARK: 动作

    func newDraft() {
        isNew = true
        selectedId = 0
        selectedJobId = 0
        dName = ""; dPosition = jobFilterId > 0 ? (store.job(jobFilterId)?.title ?? "") : ""
        dPhone = ""; dEmail = ""; dSource = ""; dYears = ""; dExpect = ""
        dStatus = "待筛选"; dRating = 0; dTags = ""; dResume = ""; dNote = ""
        dInterview = ""
        aiResult = ""; aiHint = ""; parseHint = ""
        qaItems = []; qDraft = ""; qHint = ""; reviewReport = ""; reviewHint = ""
    }

    func syncDraft(_ c: Candidate) {
        dName = c.name; dPosition = c.position; dPhone = c.phone; dEmail = c.email
        dSource = c.source; dYears = c.years; dExpect = c.expect; dStatus = c.status
        dRating = c.rating; dTags = c.tags; dResume = c.resumeText; dNote = c.note
        dInterview = c.interviewAt
        // 岗位：默认停在第一个关联岗位，报告按 简历×岗位 取
        let linked = store.jobs(for: c.id)
        selectedJobId = linked.first?.id ?? 0
        if selectedJobId > 0 {
            aiResult = store.screen(candidateId: c.id, jobId: selectedJobId)?.report ?? ""
            requirement = store.job(selectedJobId)?.jd ?? c.position
        } else {
            aiResult = c.aiReport   // 兼容老数据：没有岗位时的通用评估
            requirement = c.position
        }
        aiHint = ""; parseHint = ""
        loadQDraft()   // 生成的问题草稿按 简历×岗位 恢复（未导入也不丢）
        loadQA()   // 面试问答与复盘按 简历×岗位 各自独立
    }

    func saveDraft(silent: Bool = false) -> Int64 {
        var c = selected ?? Candidate()
        c.name = dName.trimmingCharacters(in: .whitespaces).isEmpty ? "未命名" : dName
        c.position = dPosition; c.phone = dPhone; c.email = dEmail; c.source = dSource
        c.years = dYears; c.expect = dExpect; c.status = dStatus; c.rating = dRating
        c.tags = dTags; c.resumeText = dResume; c.note = dNote; c.interviewAt = dInterview
        c.aiReport = aiResult
        let id = store.saveCandidate(c)
        qaSaveTask?.cancel()
        if !qaItems.isEmpty { store.saveQABatch(qaItems) }   // 点保存时把面试问答一起落库
        selectedId = id
        isNew = false
        if !silent { aiHint = "✅ 已保存" }
        return id
    }

    /// 批量导入入口：可多选文件，也可直接选文件夹（递归收集其中的简历）
    func pickBatchFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "导入"
        panel.message = "可多选简历文件，或直接选一个简历文件夹（PDF / Word / 图片 / txt）"
        guard panel.runModal() == .OK else { return }
        let urls = ResumeBatchAnalyzer.collect(urls: panel.urls)
        guard !urls.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "没有找到可导入的简历"
            alert.informativeText = "支持 PDF、Word、图片与 txt / md；选择文件夹时会递归查找。"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "知道了")
            alert.runModal()
            return
        }
        batchRequest = BatchImportRequest(urls: urls)
    }

    /// 截图 / UI 验收入口：--open-batch-import=<文件或文件夹>，跳过文件选择面板
    func openBatchImportIfRequested() {
        guard batchRequest == nil else { return }
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--open-batch-import=") }) else { return }
        let path = String(arg.dropFirst("--open-batch-import=".count))
        guard !path.isEmpty else { return }
        let urls = ResumeBatchAnalyzer.collect(urls: [URL(fileURLWithPath: path)])
        guard !urls.isEmpty else { return }
        batchRequest = BatchImportRequest(urls: urls)
    }

    /// 选择文件 → 先选应聘岗位（可选跳过）→ 建档 → 存附件 → 自动解析正文
    func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "导入"
        panel.allowedFileTypes = ["pdf", "doc", "docx", "rtf", "txt", "md", "png", "jpg", "jpeg", "heic", "webp"]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if store.jobs.filter({ $0.isOpen }).isEmpty {
            attach(url, jobId: nil)
        } else {
            pendingImportURL = url
            showImportJobPicker = true
        }
    }

    func attach(_ url: URL, jobId: Int64?) {
        // 没有选中候选人时，用文件名自动建档
        var cid = selectedId
        if cid == 0 || selected == nil {
            var c = Candidate()
            let parsedName = ResumePosition.personName(fromFileName: url.lastPathComponent)
            c.name = parsedName.isEmpty ? "未命名" : parsedName
            // 文件名里带岗位时先填上（如「张三-后端开发」）；正文解析完再兜底补空
            let guess = ResumePosition.guess(fileName: url.lastPathComponent, text: "")
            if guess.direction != ResumePosition.other {
                c.position = guess.direction
                c.tags = guess.title == guess.direction ? "" : guess.title
            }
            c.status = "待筛选"
            cid = store.saveCandidate(c)
            selectedId = cid
            isNew = false
            syncDraft(store.candidates.first { $0.id == cid } ?? c)
        }
        // 导入时选的岗位：建立关联，并作为当前评估口径
        if let jobId, jobId > 0 {
            store.addJobLink(candidateId: cid, jobId: jobId)
            if let j = store.job(jobId) {
                switchJob(j)
            }
        }
        guard let file = ResumeStore.shared.importFile(url, candidateId: cid) else {
            parseHint = "❌ 复制附件失败，请检查文件是否可读取"
            return
        }
        store.addCandidateFile(file)
        parse(file: file)
    }

    func parse(file: CandidateFile) {
        busyParsing = true
        parseHint = "正在解析 \(file.fileName)…"
        let url = ResumeStore.shared.url(of: file)
        let kind = file.kind
        Task.detached(priority: .userInitiated) {
            let r = ResumeParser.extract(url: url, kind: kind)
            await MainActor.run {
                busyParsing = false
                parseHint = r.hint
                if !r.text.isEmpty {
                    dResume = r.text
                    // 文件名没给出可信姓名（编号前缀 / 公司名）时，用正文的「姓名：」兜底
                    if !ResumePosition.isPlausibleName(dName) {
                        if let shown = ResumePosition.nameFromContent(r.text) {
                            dName = shown
                        } else if dName == "未命名" {
                            let code = ResumePosition.codeFromFileName(file.fileName)
                            if !code.isEmpty { dName = "未命名-\(code)" }
                        }
                    }
                    // 岗位仍是空的时候，用正文里的「求职意向 / 应聘岗位」兜底
                    if dPosition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let guess = ResumePosition.guess(fileName: file.fileName, text: r.text)
                        if guess.direction != ResumePosition.other {
                            dPosition = guess.direction
                            if dTags.isEmpty, guess.title != guess.direction { dTags = guess.title }
                        }
                    }
                    // 正文里若有联系方式，尝试补电话/邮箱
                    if dPhone.isEmpty, let m = firstMatch(of: #"1[3-9]\d{9}"#, in: r.text) { dPhone = m }
                    if dEmail.isEmpty, let m = firstMatch(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, in: r.text) { dEmail = m }
                    saveDraft()
                }
            }
        }
    }

    // MARK: 岗位切换 / 关联

    /// 切换评估口径：加载该岗位已有的初筛报告（没有就留空，等用户点评估）
    func switchJob(_ j: JobItem) {
        selectedJobId = j.id
        requirement = j.jd.isEmpty ? j.title : j.jd
        if selectedId > 0, let s = store.screen(candidateId: selectedId, jobId: j.id) {
            aiResult = s.report
            aiHint = "该岗位已有结论" + (s.verdict.isEmpty ? "" : "（建议：\(s.verdict)）")
        } else {
            aiResult = ""
            aiHint = "已切到「\(j.title)」，可点「AI 初筛」按该岗位评估"
        }
        loadQDraft()   // 每个岗位各自的生成草稿
        loadQA()   // 每个岗位一套面试问答与复盘
    }

    func linkJob(_ j: JobItem) {
        var cid = selectedId
        if cid == 0 || selected == nil { cid = saveDraft(silent: true) }   // 未建档先落库，评估结果才有归属
        store.addJobLink(candidateId: cid, jobId: j.id)
        selectedJobId = j.id
        requirement = j.jd.isEmpty ? j.title : j.jd
        aiResult = ""
        aiHint = "已关联「\(j.title)」，可点「AI 初筛」按该岗位评估"
        loadQDraft()
        loadQA()
    }

    func unlinkJob(_ j: JobItem) {
        guard selectedId > 0 else { return }
        store.removeJobLink(candidateId: selectedId, jobId: j.id)
        if selectedJobId == j.id {
            let next = store.jobs(for: selectedId).first?.id ?? 0
            selectedJobId = next
            aiResult = next > 0 ? (store.screen(candidateId: selectedId, jobId: next)?.report ?? "") : ""
            requirement = store.job(next)?.jd ?? ""
        }
    }

    func firstMatch(of pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range), let r = Range(m.range, in: text) else { return nil }
        return String(text[r])
    }

    // MARK: 面试沟通（生成问题 → 一键导入 → 记回答 → 复盘）

    /// 生成的问题草稿持久化（meta 表，按 简历×岗位 隔离）：
    /// 没点「一键添加」就切走，回来还能接着导入，不会白白生成
    var qDraftKey: String { "qdraft:\(selectedId):\(selectedJobId)" }

    func loadQDraft() {
        qHint = ""
        guard selectedId > 0, selectedJobId > 0 else { qDraft = ""; return }
        qDraft = DB.shared.metaGet(qDraftKey) ?? ""
    }

    func saveQDraft() {
        guard selectedId > 0, selectedJobId > 0 else { return }
        DB.shared.metaSet(qDraftKey, qDraft)
    }

    func clearQDraft() {
        guard selectedId > 0, selectedJobId > 0 else { return }
        DB.shared.metaSet(qDraftKey, "")
    }

    /// 未建档先落库：面试问答要挂在 candidate × job 上
    func ensureCandidate() -> Int64? {
        if selectedId > 0, selected != nil { return selectedId }
        let id = saveDraft(silent: true)
        return id > 0 ? id : nil
    }

    /// 读当前 简历 × 岗位 的问答与复盘结论
    func loadQA() {
        qaSaveTask?.cancel()
        if selectedId > 0, selectedJobId > 0 {
            qaItems = store.qaList(candidateId: selectedId, jobId: selectedJobId)
            reviewReport = store.interviewReport(candidateId: selectedId, jobId: selectedJobId)
        } else {
            qaItems = []
            reviewReport = ""
        }
        reviewHint = ""
    }

    /// 问答字段绑定：改完就地防抖落库，切走 / 切岗位都不会丢
    func qaBinding(_ idx: Int, _ keyPath: WritableKeyPath<InterviewQA, String>) -> Binding<String> {
        Binding(
            get: { idx < qaItems.count ? qaItems[idx][keyPath: keyPath] : "" },
            set: { v in
                guard idx < qaItems.count else { return }
                qaItems[idx][keyPath: keyPath] = v
                scheduleQASave()
            }
        )
    }

    func scheduleQASave() {
        qaSaveTask?.cancel()
        let snapshot = qaItems
        qaSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            store.saveQABatch(snapshot)
        }
    }

    func addBlankQA() {
        guard selectedJobId > 0, let cid = ensureCandidate() else {
            qHint = "先在「应聘岗位」里选一个岗位"
            return
        }
        qaSaveTask?.cancel()
        _ = store.saveQA(InterviewQA(candidateId: cid, jobId: selectedJobId))
        loadQA()
        qHint = "已新增一条，填上你想问的问题"
    }

    func removeQA(at idx: Int) {
        guard idx < qaItems.count else { return }
        qaSaveTask?.cancel()
        let id = qaItems[idx].id
        qaItems.remove(at: idx)
        if id > 0 { store.deleteQA(id) }
        loadQA()
    }

    /// 把生成的问题清单解析成 [(问题, 考察点)]，容错多种写法
    static func parseQuestions(_ text: String) -> [(question: String, hint: String)] {
        var out: [(String, String)] = []
        var cur: String?
        var hints: [String] = []

        func flush() {
            if let q = cur, !q.isEmpty { out.append((q, hints.joined(separator: "  "))) }
            cur = nil
            hints = []
        }

        let prefixes = ["### Q：", "### Q:", "### 问题：", "**Q：", "Q：", "Q:", "问题：", "问题:", "**问："]
        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            line = line.replacingOccurrences(of: "**", with: "")
            // 问题行：带 Q 前缀，或有序编号
            var question: String?
            for p in prefixes where line.hasPrefix(p) {
                question = String(line.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                break
            }
            if question == nil, let r = line.range(of: #"^\d+[\.、)）]\s*"#, options: .regularExpression) {
                question = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            if let q = question {
                flush()
                // 「### Q：问题 —— 考察点」这种一行写完的写法
                cur = q
                continue
            }
            guard cur != nil else { continue }
            if line.hasPrefix("考察点") || line.hasPrefix("追问") || line.hasPrefix("判断标准") || line.hasPrefix("注意") {
                hints.append(line)
            }
        }
        flush()
        return out
    }

    func addParsedQuestions() {
        guard selectedJobId > 0, let cid = ensureCandidate() else {
            qHint = "先在「应聘岗位」里选一个岗位"
            return
        }
        let parsed = Self.parseQuestions(qDraft)
        guard !parsed.isEmpty else {
            qHint = "没能从生成内容里解析出问题，可直接「新增问答」手写问题"
            return
        }
        let existing = Set(qaItems.map { $0.question.trimmingCharacters(in: .whitespaces) })
        let fresh = parsed.filter { !existing.contains($0.question) }
        guard !fresh.isEmpty else {
            qHint = "这些问题已经在面试沟通里了，没有重复添加"
            return
        }
        qaSaveTask?.cancel()
        store.addQAs(candidateId: cid, jobId: selectedJobId, items: fresh)
        clearQDraft()
        qDraft = ""
        loadQA()
        qHint = "✅ 已导入 \(fresh.count) 个问题，照着问、把候选人的回答记在下面"
    }

    func genQuestions() async {
        guard let job = store.job(selectedJobId) else {
            qHint = "先在「应聘岗位」里选一个岗位"
            return
        }
        _ = ensureCandidate()
        qBusy = true
        qDraft = ""
        qHint = "正在按「\(job.title)」准备面试问题…"
        let context = """
        应聘者：\(dName)
        应聘岗位：\(job.title)
        岗位信息：\([job.dept, job.level, job.location, job.salary.isEmpty ? "" : "薪资 \(job.salary)", "招聘 \(job.headcount) 人"].filter { !$0.isEmpty }.joined(separator: " · "))
        工作年限：\(dYears)
        期望薪资：\(dExpect)
        标签：\(dTags)

        简历正文：
        \(String(dResume.prefix(6000)))

        AI 初筛结论：
        \(aiResult.isEmpty ? "（尚未做初筛，请按简历判断）" : String(aiResult.prefix(4000)))
        """
        let input = requirement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (job.jd.isEmpty ? job.title : job.jd)
            : requirement
        do {
            let outcome = try await AgentRunner.streamInto(slug: "interview-questions", context: context,
                                                           input: input, store: store) { partial in
                qDraft = partial
            }
            qBusy = false
            let n = Self.parseQuestions(qDraft).count
            saveQDraft()   // 草稿立即落库：切走、重启都不丢，回来接着导入
            qHint = "✅ 已生成 \(n) 个问题（\(String(format: "%.1f", outcome.duration))s），点「一键添加到面试沟通」即可逐条照着问"
        } catch {
            qBusy = false
            qHint = "生成失败：\(error.localizedDescription)"
        }
    }

    func reviewInterview() {
        guard !reviewBusy else { return }
        Task { await runReview() }
    }

    func runReview() async {
        guard let job = store.job(selectedJobId) else {
            reviewHint = "先在「应聘岗位」里选一个岗位"
            return
        }
        let answered = qaItems.filter { $0.answered }
        guard !answered.isEmpty else {
            reviewHint = "先记录至少一条候选人的回答，再让 AI 复盘"
            return
        }
        guard let cid = ensureCandidate() else { return }
        qaSaveTask?.cancel()
        store.saveQABatch(qaItems)
        reviewBusy = true
        reviewReport = ""
        reviewHint = "正在结合初筛结论与 \(answered.count) 条问答复盘…"
        let transcript = qaItems.map { $0.transcriptLine }.joined(separator: "\n\n")
        let context = """
        应聘者：\(dName)
        应聘岗位：\(job.title)
        工作年限：\(dYears)
        期望薪资：\(dExpect)
        标签：\(dTags)

        简历摘要：
        \(String(dResume.prefix(3000)))

        AI 初筛结论：
        \(aiResult.isEmpty ? "（未做初筛）" : String(aiResult.prefix(3000)))

        面试问答记录：
        \(transcript)
        """
        let input = requirement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (job.jd.isEmpty ? job.title : job.jd)
            : requirement
        do {
            let outcome = try await AgentRunner.streamInto(slug: "interview-review", context: context,
                                                           input: input, store: store) { partial in
                reviewReport = partial
            }
            reviewBusy = false
            store.saveInterviewReport(candidateId: cid, jobId: job.id,
                                      report: outcome.content.isEmpty ? reviewReport : outcome.content)
            reviewHint = "✅ 复盘完成（\(String(format: "%.1f", outcome.duration))s），结论仅供参考，录用需人工决策"
        } catch {
            reviewBusy = false
            reviewHint = "复盘失败：\(error.localizedDescription)"
        }
    }

    /// 从文件名猜姓名：去掉「简历」「个人简历」「简历-」等常见前后缀与日期
    static func nameFrom(fileName: String) -> String {
        var s = fileName
        let noise = ["简历", "个人简历", "应聘", "求职", "resume", "Resume", "CV", "cv", "-", "_", "（", "）", "(", ")"]
        for n in noise { s = s.replacingOccurrences(of: n, with: " ") }
        s = s.replacingOccurrences(of: #"\d{4,}"#, with: " ", options: .regularExpression)
        let parts = s.components(separatedBy: " ").filter { !$0.isEmpty }
        let cleaned = parts.first ?? fileName
        return cleaned.count > 12 ? String(cleaned.prefix(12)) : cleaned
    }

    func screen() async {
        guard let job = store.job(selectedJobId) else {
            aiHint = "先在「应聘岗位」里选一个岗位，AI 才能按岗位要求评估"
            return
        }
        // 未建档先建档：评估结果要挂到 candidate × job 上
        var cid = selectedId
        if cid == 0 || selected == nil { cid = saveDraft(silent: true) }
        aiBusy = true
        aiResult = ""
        aiHint = "正在按「\(job.title)」评估…"
        let context = """
        应聘者：\(dName)
        应聘岗位：\(job.title)
        岗位信息：\([job.dept, job.level, job.location, job.salary.isEmpty ? "" : "薪资 \(job.salary)", "招聘 \(job.headcount) 人"].filter { !$0.isEmpty }.joined(separator: " · "))
        工作年限：\(dYears)
        期望薪资：\(dExpect)
        标签：\(dTags)

        简历正文：
        \(dResume)
        """
        let reqText = requirement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (job.jd.isEmpty ? "岗位：\(job.title)（未填写 JD，请按岗位名称判断）" : job.jd)
            : requirement
        do {
            let outcome = try await AgentRunner.streamInto(slug: "resume-screen", context: context,
                                                           input: reqText,
                                                           store: store) { partial in aiResult = partial }
            aiHint = "✅ 已按「\(job.title)」完成（\(String(format: "%.1f", outcome.duration))s），结论仅供参考，录用需人工决策"
            aiBusy = false
            // 按岗位落库：切换岗位 / 切换简历 / 重启都能回到该岗位的结论
            store.saveScreen(candidateId: cid, jobId: job.id, report: aiResult)
        } catch {
            aiHint = "运行失败：\(error.localizedDescription)"
            aiBusy = false
        }
    }
}
