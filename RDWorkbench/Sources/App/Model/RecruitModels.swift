// 招聘域模型：候选人、岗位、按岗位的初筛报告、面试问答、简历附件。
//
// 一份简历可以投多个岗位（candidate_jobs），初筛报告与面试问答都按「简历 × 岗位」各存一份，
// 所以 CandidateScreen / InterviewQA 都带 candidateId + jobId，读的时候按这组键取。
// score/verdict 是从 AI 报告正文里抠出来的冗余字段，只为列表排序，别当事实来源。
//
import Foundation

/// 应聘候选人档案（简历管理）
struct Candidate: Identifiable, Hashable {
    var id: Int64 = 0
    var name: String = ""          // 姓名
    var position: String = ""      // 应聘岗位（分类维度）
    var phone: String = ""
    var email: String = ""
    var source: String = ""        // 来源渠道：BOSS 直聘 / 内推 / 猎头 / 官网
    var status: String = "待筛选"   // 待筛选 / 已面试 / 合格 / 不合格 / 录取 / 备用
    var years: String = ""         // 工作年限
    var expect: String = ""        // 期望薪资
    var rating: Int = 0            // 评分 0-5 星
    var tags: String = ""          // 标签，逗号分隔（分类维度）
    var resumeText: String = ""    // 简历正文（从附件解析或粘贴）
    var note: String = ""          // 面试评价
    var aiReport: String = ""      // AI 初筛报告（评估 Agent 产出，切换/重启不丢）
    var interviewAt: String = ""   // 面试时间
    var createdAt: String = ""
    var updatedAt: String = ""
}

/// 招聘岗位（AI 初筛的对照标准：一份简历可对多个岗位分别评估）
struct JobItem: Identifiable, Hashable {
    var id: Int64 = 0
    var title: String = ""          // 岗位名称
    var dept: String = ""           // 部门
    var level: String = ""          // 级别（P6 / 高级 等）
    var headcount: Int = 1          // 招聘人数
    var location: String = ""       // 工作地点
    var salary: String = ""         // 薪资范围
    var status: String = "招聘中"    // 招聘中 / 已暂停 / 已关闭
    var jd: String = ""             // 岗位职责与要求（评估依据）
    var createdAt: String = ""
    var updatedAt: String = ""

    var isOpen: Bool { status == "招聘中" }
    /// 给列表/卡片用的一行摘要
    var summaryLine: String {
        [dept, level, location].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// 某份简历针对某个岗位的 AI 初筛报告（一份简历 × N 个岗位各存一份）
struct CandidateScreen: Identifiable, Hashable {
    var id: Int64 = 0
    var candidateId: Int64 = 0
    var jobId: Int64 = 0
    var report: String = ""
    var score: Int = 0              // 解析出的匹配度 0-100，列表排序用
    var verdict: String = ""        // 建议：进入面试 / 待定 / 不通过
    /// 面试沟通结束后的复盘结论（AI 结合初筛 + 问答记录再评估）
    var interviewReport: String = ""
    var updatedAt: String = ""
}

/// 面试沟通的一问一答：问题由 AI 生成，回答现场手记（一份简历 × 岗位一套）
struct InterviewQA: Identifiable, Hashable {
    var id: Int64 = 0
    var candidateId: Int64 = 0
    var jobId: Int64 = 0
    var question: String = ""
    var answer: String = ""
    var hint: String = ""           // 考察点 / 追问建议（AI 生成，面试时提示自己该听什么）
    var sort: Int = 0
    var updatedAt: String = ""

    var answered: Bool { !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// 一问一答拼成给 AI 复盘用的文本
    var transcriptLine: String {
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return "问：\(question)\n答：\(a.isEmpty ? "（未记录回答）" : a)"
    }
}

/// 候选人附件（简历原件：PDF / Word / 图片等）
struct CandidateFile: Identifiable, Hashable {
    var id: Int64 = 0
    var candidateId: Int64 = 0
    var fileName: String = ""
    var relPath: String = ""       // 相对 resumes 目录的相对路径
    var kind: String = ""          // pdf / doc / image / other
    var size: Int64 = 0
    var createdAt: String = ""
}
