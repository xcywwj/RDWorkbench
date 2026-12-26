import SwiftUI
import AppKit

// 知识库：所有已归属项目的文档统一浏览，可按项目分组、检索、改归属、上传。
// 数据来自服务端 /kb/documents（ownedOnly=true，未归属的文档不在这里出现）。
// 视觉：v3 语言（无设计稿页）—— status-rail（lead「知识库」+ 数据胶囊 + 上传）+ 玻璃面板
//      （panel head 搜索 + 按项目分组的 v3SolidCard 文档行）。
struct KnowledgeBaseView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var remote: RemoteSession
    @EnvironmentObject var app: AppState

    @State private var docs: [RemoteKbDocument] = []
    @State private var keyword = ""
    @State private var loading = false
    @State private var uploading = false
    @State private var message = ""
    @State private var previewDoc: RemoteKbDocument?

    private var filtered: [RemoteKbDocument] {
        guard !keyword.isEmpty else { return docs }
        let k = keyword.lowercased()
        return docs.filter {
            ($0.fileName ?? "").lowercased().contains(k)
            || ($0.title ?? "").lowercased().contains(k)
            || ($0.content ?? "").lowercased().contains(k)
        }
    }

    private var groups: [(pid: Int64, name: String, items: [RemoteKbDocument])] {
        var map: [Int64: [RemoteKbDocument]] = [:]
        for d in filtered {
            map[d.projectId ?? 0, default: []].append(d)
        }
        return map.keys.sorted().map { pid in
            let name = store.projects.first { $0.id == pid }?.name ?? "未归属项目"
            return (pid, name, map[pid] ?? [])
        }
    }

    var body: some View {
        V3Page(scroll: false) {
            V3StatusRail {
                V3LeadPill("知识库")
                V3Pill("文档", count: "\(docs.count)")
                if !keyword.isEmpty {
                    V3Pill("匹配", count: "\(filtered.count)")
                }
                V3Pill("项目", count: "\(groups.count)")
                if loading { ProgressView().controlSize(.small) }
                Spacer(minLength: 8)
                V3Button(uploading ? "上传中…" : "上传文档",
                         systemName: "square.and.arrow.up", kind: .primary) {
                    upload()
                }
                .disabled(uploading)
            }

            V3Panel(padding: 0, fill: true) {
                VStack(alignment: .leading, spacing: 0) {
                    V3PanelHeader("项目文档", subtitle: "\(filtered.count) 份") {
                        searchField
                    }

                    if !message.isEmpty {
                        Text(message)
                            .font(V3Font.caption)
                            .foregroundStyle(V3Color.text3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                    }

                    if docs.isEmpty {
                        V3EmptyHint(text: loading ? "正在加载…" : "还没有项目文档",
                                    detail: "到项目详情里上传文档，或在这里上传后指定归属项目。")
                            .padding(18)
                        Spacer(minLength: 0)
                    } else if filtered.isEmpty {
                        V3EmptyHint(text: "没有匹配的文档", detail: "换个关键词试试")
                            .padding(18)
                        Spacer(minLength: 0)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 18) {
                                ForEach(groups, id: \.pid) { group in
                                    groupSection(group)
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 14)
                            .padding(.bottom, 18)
                        }
                    }
                }
            }
        }
        .task { await load() }
        .onAppear { consumePendingDocument() }
        .onChange(of: app.pendingKbDocumentId) { _, _ in consumePendingDocument() }
        .sheet(item: $previewDoc) { d in
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    Text(d.fileName ?? d.title ?? "文档")
                        .font(V3Font.h2)
                        .foregroundStyle(V3Color.text)
                    Spacer(minLength: 8)
                    V3Button("关闭", kind: .secondary) { previewDoc = nil }
                }
                ScrollView {
                    if (d.content?.isEmpty ?? true) {
                        Text("这份文件是二进制格式（PDF/Word 等），正文还没解析，暂时只能看到文件信息。")
                            .font(V3Font.body)
                            .foregroundStyle(V3Color.text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        MarkdownView(text: d.content ?? "", size: 13)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(14)
                .background(V3Color.surfaceAlt, in: RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: V3Metric.cardRadius, style: .continuous)
                        .strokeBorder(V3Color.line, lineWidth: 1)
                }
            }
            .padding(22)
            .frame(minWidth: 760, minHeight: 560)
            .background(V3Color.canvas)
        }
    }

    // MARK: - 搜索框（panel head 右侧）

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(V3Color.text3)
            TextField("搜索文件名、标题或正文…", text: $keyword)
                .textFieldStyle(.plain)
                .font(V3Font.caption)
                .foregroundStyle(V3Color.text)
            if !keyword.isEmpty {
                Button { keyword = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(V3Color.textFaint)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 280, height: 34)
        .background(Color.white.opacity(0.72),
                    in: RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: V3Metric.controlRadius, style: .continuous)
                .strokeBorder(V3Color.line, lineWidth: 1)
        }
    }

    // MARK: - 分组 / 文档行

    private func groupSection(_ group: (pid: Int64, name: String, items: [RemoteKbDocument])) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(group.name)
                    .font(V3Font.labelStrong)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                V3Tag("\(group.items.count) 份", tone: .neutral)
                Spacer(minLength: 0)
            }
            VStack(spacing: 8) {
                ForEach(group.items) { d in
                    row(d)
                }
            }
        }
    }

    private func row(_ d: RemoteKbDocument) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(V3Color.brand)
                .frame(width: 34, height: 34)
                .background(V3Color.brandSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(d.fileName ?? d.title ?? "文档")
                    .font(V3Font.bodyStrong)
                    .foregroundStyle(V3Color.text)
                    .lineLimit(1)
                Text(metaText(d))
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let kind = d.kind, !kind.isEmpty {
                V3Tag(kind, tone: .neutral)
            }
            Menu {
                ForEach(store.projects) { p in
                    Button(p.name) { Task { await setProject(d, p.id) } }
                }
                Divider()
                Button("解除归属") { Task { await setProject(d, nil) } }
            } label: {
                HStack(spacing: 3) {
                    Text("改归属")
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(V3Color.text2)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Color.white.opacity(0.80),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(V3Color.line, lineWidth: 1)
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            V3Button("查看", kind: .mini) { Task { await openPreview(d) } }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .v3SolidCard()
    }

    private func metaText(_ d: RemoteKbDocument) -> String {
        var parts: [String] = []
        if let size = d.fileSize { parts.append("\(size) 字节") }
        if let mime = d.mime, !mime.isEmpty { parts.append(mime) }
        if let updated = d.updatedAt, !updated.isEmpty { parts.append(updated) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    // MARK: - 数据

    /// 列表明细里的 content 只有 200 字摘要；预览前再向服务端取一次全文，Markdown 才不会在摘要末尾被截断。
    private func openPreview(_ d: RemoteKbDocument) async {
        do {
            previewDoc = try await remote.kbDocument(id: d.id)
        } catch {
            message = "加载文档失败：\(error.localizedDescription)"
        }
    }

    /// AI 回答里的知识库引用（workbench://kb/document/<id>）→ 打开那一份原文
    private func consumePendingDocument() {
        guard let id = app.pendingKbDocumentId else { return }
        app.pendingKbDocumentId = nil
        Task {
            do {
                previewDoc = try await remote.kbDocument(id: id)
            } catch {
                message = "打开知识库原文失败：\(error.localizedDescription)"
            }
        }
    }

    private func load() async {
        loading = true
        docs = (try? await remote.kbDocuments(projectId: nil)) ?? []
        loading = false
    }

    private func setProject(_ d: RemoteKbDocument, _ projectId: Int64?) async {
        do {
            try await remote.setKbDocumentProject(id: d.id, projectId: projectId)
            await load()
            message = projectId == nil ? "已解除归属" : "已改归属"
        } catch {
            message = "操作失败：\(error.localizedDescription)"
        }
    }

    private func upload() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        uploading = true
        Task {
            for url in urls {
                do {
                    try await remote.uploadKbDocument(projectId: nil, fileURL: url)
                } catch {
                    message = "上传失败：\(error.localizedDescription)"
                }
            }
            await load()
            uploading = false
            message = "已上传 \(urls.count) 个文件，可在列表里指定归属项目"
        }
    }
}
