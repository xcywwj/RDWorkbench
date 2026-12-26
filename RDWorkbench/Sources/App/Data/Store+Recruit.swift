// Store 的招聘域读写：候选人、岗位、简历↔岗位关联、按岗位的初筛报告与面试问答。
//
// 报告和问答都以「简历 × 岗位」为主键，删候选人/岗位时要连带清理关联表（见 deleteCandidate / deleteJob），
// 漏清会留下孤儿记录，列表里就会出现点不开的条目。
// parseScore / parseVerdict 从 AI 报告正文里抠分数与结论，只用于排序展示，抠不到就当 0。
//
import Foundation

extension Store {

    // candidates（简历管理）
    func saveCandidate(_ c: Candidate) -> Int64 {
        let now = DateUtil.now()
        if c.id == 0 {
            let newId = db.run("INSERT INTO candidates(name,position,phone,email,source,status,years,expect,rating,tags,resume_text,note,ai_report,interview_at,created_at,updated_at,org_id) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                               [c.name, c.position, c.phone, c.email, c.source, c.status, c.years, c.expect,
                                c.rating, c.tags, c.resumeText, c.note, c.aiReport, c.interviewAt, now, now, currentOrgId])
            reload()
            return newId
        } else {
            db.run("UPDATE candidates SET name=?,position=?,phone=?,email=?,source=?,status=?,years=?,expect=?,rating=?,tags=?,resume_text=?,note=?,ai_report=?,interview_at=?,updated_at=? WHERE id=?",
                   [c.name, c.position, c.phone, c.email, c.source, c.status, c.years, c.expect,
                    c.rating, c.tags, c.resumeText, c.note, c.aiReport, c.interviewAt, now, c.id])
            reload()
            return c.id
        }
    }

    func deleteCandidate(_ id: Int64) {
        db.run("DELETE FROM candidates WHERE id=?", [id])
        for f in candidateFiles where f.candidateId == id {
            ResumeStore.shared.deleteFile(f)
        }
        db.run("DELETE FROM candidate_files WHERE candidate_id=?", [id])
        db.run("DELETE FROM candidate_jobs WHERE candidate_id=?", [id])
        db.run("DELETE FROM candidate_screens WHERE candidate_id=?", [id])
        db.run("DELETE FROM candidate_interview_qa WHERE candidate_id=?", [id])
        reload()
    }

    /// 批量导入的一份简历：建档 + 正文 + 附件一次写入。
    /// 附件复制失败时回滚刚建的档案，避免列表里出现「有档案、打不开简历」的空条目。
    @discardableResult
    func importCandidate(name: String, position: String, phone: String, email: String,
                         years: String, tags: String, resumeText: String, fileURL: URL) -> Int64? {
        var c = Candidate()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        c.name = trimmedName.isEmpty ? "未命名" : trimmedName
        c.position = position
        c.phone = phone
        c.email = email
        c.years = years
        c.tags = tags
        c.status = "待筛选"
        c.resumeText = resumeText
        let cid = saveCandidate(c)
        guard cid > 0 else { return nil }
        guard let f = ResumeStore.shared.importFile(fileURL, candidateId: cid) else {
            deleteCandidate(cid)
            return nil
        }
        addCandidateFile(f)
        return cid
    }

    // MARK: 招聘岗位

    @discardableResult
    func saveJob(_ j: JobItem) -> Int64 {
        let now = DateUtil.now()
        if j.id == 0 {
            db.run("INSERT INTO jobs(title,dept,level,headcount,location,salary,status,jd,created_at,updated_at,org_id) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                   [j.title, j.dept, j.level, j.headcount, j.location, j.salary, j.status, j.jd, now, now, currentOrgId])
            let id = Int64(db.query("SELECT last_insert_rowid() AS id").first?["id"] ?? "0") ?? 0
            reload()
            return id
        } else {
            db.run("UPDATE jobs SET title=?,dept=?,level=?,headcount=?,location=?,salary=?,status=?,jd=?,updated_at=? WHERE id=?",
                   [j.title, j.dept, j.level, j.headcount, j.location, j.salary, j.status, j.jd, now, j.id])
            reload()
            return j.id
        }
    }

    func deleteJob(_ id: Int64) {
        db.run("DELETE FROM jobs WHERE id=?", [id])
        db.run("DELETE FROM candidate_jobs WHERE job_id=?", [id])
        db.run("DELETE FROM candidate_screens WHERE job_id=?", [id])
        db.run("DELETE FROM candidate_interview_qa WHERE job_id=?", [id])
        reload()
    }

    func job(_ id: Int64) -> JobItem? { jobs.first { $0.id == id } }

    /// 某简历关联的岗位（按岗位表排序）
    func jobs(for candidateId: Int64) -> [JobItem] {
        let ids = candidateJobMap[candidateId] ?? []
        return jobs.filter { ids.contains($0.id) }
    }

    func addJobLink(candidateId: Int64, jobId: Int64) {
        db.run("INSERT OR IGNORE INTO candidate_jobs(candidate_id,job_id,created_at) VALUES(?,?,?)",
               [candidateId, jobId, DateUtil.now()])
        // 主投岗位文本同步成该岗位名（列表展示用）
        if let j = job(jobId) { db.run("UPDATE candidates SET position=? WHERE id=?", [j.title, candidateId]) }
        reload()
    }

    func removeJobLink(candidateId: Int64, jobId: Int64) {
        db.run("DELETE FROM candidate_jobs WHERE candidate_id=? AND job_id=?", [candidateId, jobId])
        reload()
    }

    // MARK: 按岗位的 AI 初筛报告

    func screen(candidateId: Int64, jobId: Int64) -> CandidateScreen? {
        candidateScreens.first { $0.candidateId == candidateId && $0.jobId == jobId }
    }

    func saveScreen(candidateId: Int64, jobId: Int64, report: String) {
        let parsed = CandidateScreen(report: report,
                                     score: Self.parseScore(report),
                                     verdict: Self.parseVerdict(report))
        db.run("""
            INSERT INTO candidate_screens(candidate_id,job_id,report,score,verdict,updated_at)
            VALUES(?,?,?,?,?,?)
            ON CONFLICT(candidate_id,job_id) DO UPDATE SET report=excluded.report,score=excluded.score,verdict=excluded.verdict,updated_at=excluded.updated_at
            """,
               [candidateId, jobId, report, parsed.score, parsed.verdict, DateUtil.now()])
        reload()
    }

    // MARK: 面试沟通（一问一答）

    /// 某简历 × 岗位的面试问答（按顺序）
    func qaList(candidateId: Int64, jobId: Int64) -> [InterviewQA] {
        interviewQAs.filter { $0.candidateId == candidateId && $0.jobId == jobId }
    }

    /// 批量追加问题（AI 生成的整份清单「一键添加」）
    @discardableResult
    func addQAs(candidateId: Int64, jobId: Int64, items: [(question: String, hint: String)]) -> Int {
        guard candidateId > 0, !items.isEmpty else { return 0 }
        let now = DateUtil.now()
        var next = (qaList(candidateId: candidateId, jobId: jobId).map { $0.sort }.max() ?? -1) + 1
        for it in items {
            let q = it.question.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty { continue }
            db.run("INSERT INTO candidate_interview_qa(candidate_id,job_id,question,answer,hint,sort,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?)",
                   [candidateId, jobId, q, "", it.hint, next, now, now])
            next += 1
        }
        reload()
        return next
    }

    /// 单条问答：id 为 0 时新建
    @discardableResult
    func saveQA(_ qa: InterviewQA) -> Int64 {
        let now = DateUtil.now()
        if qa.id == 0 {
            let next = (qaList(candidateId: qa.candidateId, jobId: qa.jobId).map { $0.sort }.max() ?? -1) + 1
            let id = db.run("INSERT INTO candidate_interview_qa(candidate_id,job_id,question,answer,hint,sort,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?)",
                            [qa.candidateId, qa.jobId, qa.question, qa.answer, qa.hint, next, now, now])
            reload()
            return id
        }
        db.run("UPDATE candidate_interview_qa SET question=?,answer=?,hint=?,updated_at=? WHERE id=?",
               [qa.question, qa.answer, qa.hint, now, qa.id])
        reload()
        return qa.id
    }

    func deleteQA(_ id: Int64) {
        db.run("DELETE FROM candidate_interview_qa WHERE id=?", [id])
        reload()
    }

    /// 批量保存（面试现场边问边记，防抖写入：整批一次 reload）
    func saveQABatch(_ items: [InterviewQA]) {
        let now = DateUtil.now()
        for qa in items where qa.id > 0 {
            db.run("UPDATE candidate_interview_qa SET question=?,answer=?,hint=?,updated_at=? WHERE id=?",
                   [qa.question, qa.answer, qa.hint, now, qa.id])
        }
        reload()
    }

    /// 面试复盘结论（挂在 简历×岗位 的初筛记录上，不覆盖初筛报告）
    func interviewReport(candidateId: Int64, jobId: Int64) -> String {
        screen(candidateId: candidateId, jobId: jobId)?.interviewReport ?? ""
    }

    func saveInterviewReport(candidateId: Int64, jobId: Int64, report: String) {
        let now = DateUtil.now()
        db.run("""
            INSERT INTO candidate_screens(candidate_id,job_id,report,score,verdict,interview_report,updated_at)
            VALUES(?,?,'',0,'',?,?)
            ON CONFLICT(candidate_id,job_id) DO UPDATE SET interview_report=excluded.interview_report, updated_at=excluded.updated_at
            """,
               [candidateId, jobId, report, now])
        reload()
    }

    /// 从报告里抠匹配度（形如「匹配度：70/100」「70 分」）
    static func parseScore(_ report: String) -> Int {        let patterns = [#"匹配度[：: ]*\s*(\d{1,3})\s*/\s*100"#, #"匹配度[：: ]*\s*(\d{1,3})"#, #"(\d{2,3})\s*分"#]
        for p in patterns {
            if let re = try? NSRegularExpression(pattern: p),
               let m = re.firstMatch(in: report, range: NSRange(report.startIndex..., in: report)),
               m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: report),
               let v = Int(report[r]), v >= 0, v <= 100 { return v }
        }
        return 0
    }

    /// 从报告里抠结论（进入面试 / 待定 / 不通过）
    static func parseVerdict(_ report: String) -> String {
        for v in ["进入面试", "待定", "不通过", "通过", "推荐"] where report.contains(v) { return v }
        return ""
    }

    /// 只改状态（列表上快速流转）
    func setCandidateStatus(_ id: Int64, _ status: String) {
        db.run("UPDATE candidates SET status=?, updated_at=? WHERE id=?", [status, DateUtil.now(), id])
        reload()
    }

    func addCandidateFile(_ f: CandidateFile) {
        db.run("INSERT INTO candidate_files(candidate_id,file_name,rel_path,kind,size,created_at) VALUES(?,?,?,?,?,?)",
               [f.candidateId, f.fileName, f.relPath, f.kind, f.size, DateUtil.now()])
        reload()
    }

    func deleteCandidateFile(_ id: Int64) {
        if let f = candidateFiles.first(where: { $0.id == id }) { ResumeStore.shared.deleteFile(f) }
        db.run("DELETE FROM candidate_files WHERE id=?", [id])
        reload()
    }

    func files(of candidateId: Int64) -> [CandidateFile] {
        candidateFiles.filter { $0.candidateId == candidateId }
    }
}
