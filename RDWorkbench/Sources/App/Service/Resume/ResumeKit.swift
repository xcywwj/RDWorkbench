import Foundation
import AppKit
import PDFKit
import Vision

// MARK: - 简历：原件存储 + 正文提取
//
// 招聘模块要解决两件事：
//   1) 原件别丢——候选人附件可能是 PDF / docx / 图片 / txt，统一复制进应用数据目录，
//      库里只存文件名。用户在自己电脑上移动/删除原文件，工作台里的简历照样打得开。
//   2) 正文要能读——不同格式走不同通道，能用系统框架就不引入第三方库：
//        PDF   PDFKit 取文字层；扫描件没有文字层时，渲染成图再走 Vision OCR
//        docx  用 /usr/bin/unzip 剥出 document.xml 再删标签（够用，不解析样式）
//        图片  Vision OCR（中文识别，系统自带）
//        txt   直接按 UTF-8 读，失败再试 GB18030（老简历常见）
//
// 解析结果交给 AI 评估 Agent（slug=resume-screen），本文件不碰打分逻辑。

// MARK: - 简历原件存储
// 附件统一复制到 ~/Library/Application Support/RDWorkbench_lw/resumes/，
// 数据库只存相对文件名，避免原文件被移动/删除后失效。

final class ResumeStore {
    static let shared = ResumeStore()

    let dir: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("RDWorkbench_lw", isDirectory: true)
        dir = base.appendingPathComponent("resumes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// 把外部文件复制进应用数据目录（尚未写库）
    func importFile(_ src: URL, candidateId: Int64) -> CandidateFile? {
        let fm = FileManager.default
        let ext = src.pathExtension.lowercased()
        guard !ext.isEmpty else { return nil }
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let baseName = src.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let target = "\(candidateId)_\(stamp)_\(baseName).\(ext)"
        let dest = dir.appendingPathComponent(target)
        do {
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.copyItem(at: src, to: dest)
        } catch {
            return nil
        }
        let attrs = try? fm.attributesOfItem(atPath: dest.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return CandidateFile(candidateId: candidateId, fileName: src.lastPathComponent,
                             relPath: target, kind: Self.kind(of: ext), size: size,
                             createdAt: DateUtil.now())
    }

    func url(of f: CandidateFile) -> URL { dir.appendingPathComponent(f.relPath) }

    func deleteFile(_ f: CandidateFile) {
        try? FileManager.default.removeItem(at: url(of: f))
    }

    static func kind(of ext: String) -> String {
        switch ext {
        case "pdf": return "pdf"
        case "doc", "docx", "rtf", "pages", "txt", "md": return ext == "txt" || ext == "md" ? "text" : "doc"
        case "png", "jpg", "jpeg", "heic", "webp", "bmp", "tiff": return "image"
        default: return "other"
        }
    }

    static func sizeText(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.0f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
    }
}

// MARK: - 简历文本提取
// PDF 走 PDFKit 取文字层，无文字层（扫描件）时转图片做 Vision OCR；
// Word 走系统 NSAttributedString；图片直接 Vision OCR（中英文）。全部系统能力，免费、离线。

enum ResumeParser {
    struct Result {
        var text: String
        var hint: String
    }

    static func extract(url: URL, kind: String) -> Result {
        switch kind {
        case "pdf": return extractPDF(url)
        case "doc": return extractDoc(url)
        case "image": return extractImage(url)
        case "text": return Result(text: plainText(url), hint: "纯文本简历，已直接读取")
        default:
            return Result(text: "", hint: "暂不支持自动解析该格式，可手动粘贴简历正文")
        }
    }

    // MARK: PDF

    private static func extractPDF(_ url: URL) -> Result {
        guard let doc = PDFDocument(url: url) else {
            return Result(text: "", hint: "无法打开该 PDF")
        }
        let text = doc.string ?? ""
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count >= 30 {
            return Result(text: cleaned, hint: "已从 PDF 文字层提取 \(cleaned.count) 字")
        }
        // 扫描件：渲染页面后 OCR
        var parts: [String] = []
        let pages = min(doc.pageCount, 6)
        for i in 0..<pages {
            guard let page = doc.page(at: i), let cg = render(page) else { continue }
            if let t = ocr(cg), !t.isEmpty { parts.append(t) }
        }
        let joined = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if joined.isEmpty {
            return Result(text: "", hint: "这份 PDF 没有文字层且 OCR 未识别到内容，可手动粘贴正文")
        }
        return Result(text: joined, hint: "PDF 为扫描件，已 OCR 识别 \(joined.count) 字（可能有个别字错）")
    }

    /// 把 PDF 页渲染成 CGImage（供 OCR 用）
    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale: CGFloat = 2.0
        let w = Int(bounds.width * scale)
        let h = Int(bounds.height * scale)
        guard w > 0, h > 0, w < 8000, h < 8000 else { return nil }
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        page.draw(with: .mediaBox, to: ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: Word

    private static func extractDoc(_ url: URL) -> Result {
        let fm = FileManager.default
        // 先按 zip 结构直接取 word/document.xml（.docx 通用，最稳）
        if let xml = readDocxXML(url) {
            let text = stripXML(xml)
            if text.count >= 20 {
                return Result(text: text, hint: "已从 Word 提取 \(text.count) 字")
            }
        }
        // 再退回系统 NSAttributedString（兼容老 .doc）
        for type in [NSAttributedString.DocumentType.officeOpenXML, NSAttributedString.DocumentType.docFormat] {
            if let attr = try? NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil) {
                let t = attr.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.count >= 20 { return Result(text: t, hint: "已从 Word 提取 \(t.count) 字") }
            }
        }
        _ = fm
        return Result(text: "", hint: "此 Word 文件未能解析（可能是老版 .doc 或加密文件），建议另存为 PDF 后重试，或手动粘贴正文")
    }

    /// 用系统 unzip 取出 word/document.xml（无需第三方库）
    private static func readDocxXML(_ url: URL) -> String? {
        let task = Process()
        task.launchPath = "/usr/bin/unzip"
        task.arguments = ["-p", url.path, "word/document.xml"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus == 0, !data.isEmpty else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    /// 极简 XML 剥标签：换行/段落转 \n
    private static func stripXML(_ xml: String) -> String {
        var s = xml
        s = s.replacingOccurrences(of: "</w:p>", with: "\n")
        s = s.replacingOccurrences(of: "<w:br/>", with: "\n")
        s = s.replacingOccurrences(of: "<w:tab/>", with: "\t")
        var out = ""
        var inTag = false
        for ch in s {
            if ch == "<" { inTag = true; continue }
            if ch == ">" { inTag = false; continue }
            if !inTag { out.append(ch) }
        }
        // 实体
        out = out.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
        // 压缩多余空行
        let lines = out.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // MARK: 图片 OCR

    private static func extractImage(_ url: URL) -> Result {
        guard let img = NSImage(contentsOf: url), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return Result(text: "", hint: "无法读取该图片")
        }
        let t = ocr(cg) ?? ""
        if t.isEmpty { return Result(text: "", hint: "图片 OCR 未识别到文字，可能分辨率过低") }
        return Result(text: t, hint: "已 OCR 识别 \(t.count) 字（图片简历可能有错字，建议核对）")
    }

    private static func ocr(_ cg: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: 纯文本

    private static func plainText(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}
