import Foundation

// 批量导入简历的无 UI 自检：分析目录里的简历 → 建档 → 存附件，打印逐份结果后退出。
//
// 为什么要它：文件选择面板与逐份勾选没法在无辅助访问权限的机器上自动点，
// 但「识别岗位 → 建档 → 附件落盘」这条主链路必须能被真实验证。
// 只写当前 App 数据目录；自动化验收时用 CFFIXED_USER_HOME 指到临时目录，不碰真实库。
//
// 用法：研发管理工作台 --resume-batch-smoke=/path/to/简历文件夹
// 输出：RESUME_BATCH row=文件名|姓名|方向|原始岗位|来源|cid=…
//       RESUME_BATCH files=N imported=M failed=K db_candidates=X db_files=Y
//       RESUME_BATCH ok=1

extension AppState {
    func runResumeBatchSmoke(path: String) {
        let urls = ResumeBatchAnalyzer.collect(urls: [URL(fileURLWithPath: path)])
        guard !urls.isEmpty else {
            print("RESUME_BATCH error=目录里没有可导入的简历 path=\(path)")
            Foundation.exit(2)
        }

        var imported = 0
        var failed = 0
        for url in urls {
            let a = ResumeBatchAnalyzer.analyze(url: url)
            guard a.ok else {
                print("RESUME_BATCH row=\(url.lastPathComponent)|跳过|格式不支持")
                failed += 1
                continue
            }
            var tags = a.positionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if tags == a.position { tags = "" }
            if let cid = store.importCandidate(name: a.name, position: a.position, phone: a.phone,
                                               email: a.email, years: a.years, tags: tags,
                                               resumeText: a.text, fileURL: url) {
                print("RESUME_BATCH row=\(url.lastPathComponent)|\(a.name)|\(a.position)|\(a.positionTitle)|\(a.positionSource)|cid=\(cid)")
                imported += 1
            } else {
                print("RESUME_BATCH row=\(url.lastPathComponent)|失败|附件复制失败")
                failed += 1
            }
        }

        let candidates = DB.shared.query("SELECT COUNT(*) AS n FROM candidates").first?["n"] ?? "?"
        let files = DB.shared.query("SELECT COUNT(*) AS n FROM candidate_files").first?["n"] ?? "?"
        print("RESUME_BATCH files=\(urls.count) imported=\(imported) failed=\(failed) db_candidates=\(candidates) db_files=\(files)")
        print("RESUME_BATCH ok=\(failed == 0 ? 1 : 0)")
        Foundation.exit(failed == 0 ? 0 : 1)
    }
}
