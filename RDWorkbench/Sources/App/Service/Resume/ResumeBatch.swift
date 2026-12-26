import Foundation

// 批量导入的「分析结果」与「一行预览数据」。
//
// 分工：本文件只负责把文件变成可确认的一行（姓名 / 岗位方向 / 联系方式 / 正文），
// 真正写库（建档 + 存附件 + 关联）在 Store+Recruit.importCandidate，界面在 BatchImportSheet。
// 之所以先分析再导入：解析 PDF / OCR 时用户要看到逐份进度，且岗位识别结果要允许逐条改。

/// 单份简历的分析结果（纯数据，可跨线程返回）
struct ResumeBatchAnalysis {
    var name: String = "未命名"
    var position: String = ResumePosition.other
    var positionTitle: String = ""
    var positionSource: String = "未识别"
    var phone: String = ""
    var email: String = ""
    var years: String = ""
    var text: String = ""
    var chars: Int = 0
    var size: Int64 = 0
    /// 非致命提示（正文没解析出来 / 岗位没识别出来），不影响建档
    var warning: String = ""
    /// false = 格式不支持，连建档都不做
    var ok: Bool = true
}

enum ResumeBatchAnalyzer {
    /// 支持导入的扩展名（与 NSOpenPanel 的允许类型、ResumeStore.kind 保持一致）
    static let supportedExtensions: Set<String> = [
        "pdf", "doc", "docx", "rtf", "txt", "md", "png", "jpg", "jpeg", "heic", "webp", "bmp", "tiff",
    ]

    /// 批量导入入口用：文件直接收，文件夹递归收集（跳过隐藏文件与 .app 等包内文件）
    static func collect(urls: [URL]) -> [URL] {
        var out: [URL] = []
        let fm = FileManager.default
        for url in urls {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir {
                let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey]
                guard let en = fm.enumerator(at: url, includingPropertiesForKeys: keys,
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let f as URL in en {
                    let ext = f.pathExtension.lowercased()
                    guard supportedExtensions.contains(ext) else { continue }
                    let isFile = (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile ?? true
                    if isFile { out.append(f) }
                }
            } else if supportedExtensions.contains(url.pathExtension.lowercased()) {
                out.append(url)
            }
        }
        // 同一文件被选两次 / 文件夹和文件都选了：按标准化路径去重
        var seen = Set<String>()
        return out
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// 后台线程调用：读正文 + 识别姓名/岗位/联系方式，不碰数据库
    static func analyze(url: URL) -> ResumeBatchAnalysis {
        var a = ResumeBatchAnalysis()
        let ext = url.pathExtension.lowercased()
        let kind = ResumeStore.kind(of: ext)
        guard kind != "other" else {
            a.ok = false
            a.warning = "不支持的文件格式"
            return a
        }

        let result = ResumeParser.extract(url: url, kind: kind)
        a.text = result.text
        a.chars = result.text.count
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        a.size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

        let guess = ResumePosition.guess(fileName: url.lastPathComponent, text: result.text)
        a.position = guess.direction
        a.positionTitle = guess.title
        a.positionSource = guess.source

        // 正文里的「姓名：」比文件名更准；文件名兜底
        a.name = ResumePosition.nameFromContent(result.text)
            ?? ResumePosition.personName(fromFileName: url.lastPathComponent)
        if !ResumePosition.isPlausibleName(a.name) {
            // 姓名被隐去（***）或只识别到公司名时用编号兜底，至少每份简历可区分，导入后还能改名
            let code = ResumePosition.codeFromFileName(url.lastPathComponent)
            a.name = code.isEmpty ? "未命名" : "未命名-\(code)"
        }

        a.phone = ResumePosition.phone(in: result.text)
        a.email = ResumePosition.email(in: result.text)
        a.years = ResumePosition.years(in: result.text)

        if result.text.isEmpty {
            a.warning = "正文未解析：\(result.hint)"
        } else if guess.source == "未识别" {
            a.warning = "未识别出岗位，请手动选方向"
        }
        return a
    }
}

/// 批量导入对话框里的一行（分析前/后都可用，字段可被用户改）
struct BatchResumeItem: Identifiable {
    enum State: String {
        case pending, parsing, ready, failed, imported
    }

    let id = UUID()
    let url: URL
    let fileName: String

    var name: String
    var position: String = ResumePosition.other
    var positionTitle: String = ""
    var positionSource: String = "未识别"
    var phone: String = ""
    var email: String = ""
    var years: String = ""
    var chars: Int = 0
    var size: Int64 = 0
    var text: String = ""
    /// 行内提示（识别不到岗位 / 正文未解析 / 同名附件已导入）
    var message: String = ""
    var include: Bool = true
    var state: State = .pending
    /// 用户手动改过方向后，不再被二次分析覆盖（当前流程只分析一次，留作语义标记）
    var manualPosition = false

    init(url: URL) {
        self.url = url
        self.fileName = url.lastPathComponent
        self.name = ResumePosition.personName(fromFileName: url.lastPathComponent)
        if self.name.isEmpty { self.name = "未命名" }
    }

    mutating func apply(_ a: ResumeBatchAnalysis) {
        if !manualPosition {
            position = a.position
            positionTitle = a.positionTitle
            positionSource = a.positionSource
        }
        name = a.name
        phone = a.phone
        email = a.email
        years = a.years
        chars = a.chars
        size = a.size
        text = a.text
        message = a.warning
        state = a.ok ? .ready : .failed
        if !a.ok { include = false }
    }

    var canImport: Bool { include && state == .ready }
}
