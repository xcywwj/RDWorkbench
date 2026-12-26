import SwiftUI

// 批量导入简历：选一批文件（或文件夹）→ 逐份读正文、识别姓名/岗位方向 → 确认后建档。
//
// 为什么分「解析」和「导入」两段：
//   1) 解析可能很慢（扫描件要 OCR），必须有进度条与正在处理哪一份的可见反馈；
//   2) 岗位方向是用户用来筛简历的主维度，识别结果要允许逐条改，确认后才写库。
// 解析阶段不写数据库；只有点「导入」才建档，中途关窗不会留下半截数据。
// 默认跳过「同名附件已导入」的条目，防止同一批文件重复点两次造成重复档案。

struct BatchImportSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    let urls: [URL]
    /// 导入结束后把第一份新建档案的 id 交回列表，关窗后自动选中它
    let onImported: (Int64) -> Void

    @State private var rows: [BatchResumeItem]
    @State private var phase: Phase = .analyzing
    @State private var done = 0
    @State private var total = 0
    @State private var currentFile = ""
    @State private var summary = ""
    @State private var stopRequested = false
    @State private var firstImportedId: Int64 = 0

    enum Phase: Equatable {
        case analyzing, ready, importing, done
    }

    init(urls: [URL], onImported: @escaping (Int64) -> Void) {
        self.urls = urls
        self.onImported = onImported
        _rows = State(initialValue: urls.map { BatchResumeItem(url: $0) })
        _total = State(initialValue: urls.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            progressBlock
            tableHeader
            Divider().overlay(DSColor.borderSoft)
            rowList
            footer
        }
        .padding(20)
        .frame(width: 800, height: 620)
        .background(DSColor.bg)
        .task { await analyzeAll() }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("批量导入简历").font(.system(size: 16, weight: .semibold)).foregroundStyle(DSColor.text)
                Text("共 \(rows.count) 个文件 · 岗位从文件名与简历正文自动识别，可逐条修改；导入后按「岗位方向」筛选与搜索")
                    .font(DSFont.caption).foregroundStyle(DSColor.textMuted)
            }
            Spacer(minLength: 0)
            if phase == .analyzing || phase == .importing {
                Button("停止") { stopRequested = true }
                    .buttonStyle(.dsSecondary)
            }
        }
    }

    private var progressBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(statusText)
                    .font(DSFont.caption)
                    .foregroundStyle(phase == .done ? DSColor.successText : DSColor.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
            }
            ProgressView(value: progress, total: 1)
                .progressViewStyle(.linear)
                .tint(phase == .done ? DSColor.success : DSColor.primary)
            if phase != .analyzing, !directionSummary.isEmpty {
                Text(directionSummary)
                    .font(DSFont.micro)
                    .foregroundStyle(DSColor.textTertiary)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).fill(DSColor.surface))
        .overlay(RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous).stroke(DSColor.borderSoft, lineWidth: 1))
    }

    private var tableHeader: some View {
        HStack(spacing: 8) {
            Text("").frame(width: 22, alignment: .leading)
            Text("文件").frame(width: 210, alignment: .leading)
            Text("姓名").frame(width: 96, alignment: .leading)
            Text("岗位方向").frame(width: 86, alignment: .leading)
            Text("来源").frame(width: 56, alignment: .leading)
            Text("正文").frame(width: 50, alignment: .trailing)
            Text("状态").frame(width: 70, alignment: .leading)
            Spacer(minLength: 0)
        }
        .font(DSFont.micro)
        .foregroundStyle(DSColor.textTertiary)
        .padding(.horizontal, 2)
    }

    // MARK: 列表

    private var rowList: some View {
        ScrollView(showsIndicators: true) {
            VStack(spacing: 0) {
                ForEach($rows) { $row in
                    rowView($row)
                    Divider().overlay(DSColor.divider)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func rowView(_ row: Binding<BatchResumeItem>) -> some View {
        let item = row.wrappedValue
        return HStack(spacing: 8) {
            Toggle("", isOn: row.include)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(item.state != .ready)
                .frame(width: 22, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(DSFont.caption)
                    .foregroundStyle(item.state == .failed ? DSColor.textMuted : DSColor.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !item.message.isEmpty {
                    Text(item.message)
                        .font(DSFont.micro)
                        .foregroundStyle(item.state == .failed ? DSColor.dangerText : DSColor.warningText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if !item.positionTitle.isEmpty, item.positionTitle != item.position {
                    Text("原始岗位：\(item.positionTitle)")
                        .font(DSFont.micro)
                        .foregroundStyle(DSColor.textTertiary)
                        .lineLimit(1)
                }
            }
            .frame(width: 210, alignment: .leading)

            TextField("姓名", text: row.name)
                .wbTextField()
                .disabled(item.state != .ready)
                .frame(width: 96)

            positionMenu(row)
                .frame(width: 86)

            Text(item.positionSource == "简历内容" ? "正文" : item.positionSource)
                .font(DSFont.micro)
                .foregroundStyle(DSColor.textTertiary)
                .frame(width: 56, alignment: .leading)

            Text(item.chars > 0 ? "\(item.chars)字" : "—")
                .font(DSFont.micro)
                .foregroundStyle(DSColor.textTertiary)
                .frame(width: 50, alignment: .trailing)

            stateView(item)
                .frame(width: 70, alignment: .leading)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 2)
    }

    private func positionMenu(_ row: Binding<BatchResumeItem>) -> some View {
        Menu {
            ForEach(ResumePosition.directions, id: \.self) { direction in
                Button {
                    row.wrappedValue.position = direction
                    row.wrappedValue.manualPosition = true
                } label: {
                    if row.wrappedValue.position == direction {
                        Label(direction, systemImage: "checkmark")
                    } else {
                        Text(direction)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(row.wrappedValue.position)
                    .font(DSFont.caption)
                    .foregroundStyle(row.wrappedValue.position == ResumePosition.other ? DSColor.textMuted : DSColor.text)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(DSColor.textTertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: DSRadius.tag + 2, style: .continuous).fill(DSColor.surface))
            .overlay(RoundedRectangle(cornerRadius: DSRadius.tag + 2, style: .continuous)
                .stroke(row.wrappedValue.position == ResumePosition.other ? DSColor.borderStrong : DSColor.borderSoft, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .disabled(row.wrappedValue.state == .failed || row.wrappedValue.state == .imported)
        .help("岗位方向用于筛选与搜索；识别不准时在这里改")
    }

    @ViewBuilder
    private func stateView(_ item: BatchResumeItem) -> some View {
        switch item.state {
        case .pending:
            Text("等待").font(DSFont.micro).foregroundStyle(DSColor.textTertiary)
        case .parsing:
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("解析中").font(DSFont.micro).foregroundStyle(DSColor.textMuted)
            }
        case .ready:
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(DSColor.success)
                Text("就绪").font(DSFont.micro).foregroundStyle(DSColor.textSecondary)
            }
        case .failed:
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(DSColor.warning)
                Text("跳过").font(DSFont.micro).foregroundStyle(DSColor.textMuted)
            }
        case .imported:
            HStack(spacing: 4) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).foregroundStyle(DSColor.successText)
                Text("已导入").font(DSFont.micro).foregroundStyle(DSColor.successText)
            }
        }
    }

    // MARK: 底部

    private var footer: some View {
        HStack(spacing: 10) {
            Text(footerText)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.textMuted)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(phase == .done ? "关闭" : "取消") { dismiss() }
                .buttonStyle(.dsSecondary)
            if phase == .ready {
                Button("导入 \(selectedCount) 份") {
                    Task { await importAll() }
                }
                .buttonStyle(.dsPrimary)
                .disabled(selectedCount == 0)
            }
        }
    }

    // MARK: 状态文案

    private var progress: Double {
        guard total > 0 else { return phase == .done ? 1 : 0 }
        return min(1, max(0, Double(done) / Double(total)))
    }

    private var statusText: String {
        switch phase {
        case .analyzing:
            let index = min(done + 1, max(total, 1))
            return currentFile.isEmpty ? "准备读取 \(total) 份简历…" : "正在读取 \(index)/\(total) · \(currentFile)"
        case .importing:
            let index = min(done + 1, max(total, 1))
            return currentFile.isEmpty ? "正在导入…" : "正在导入 \(index)/\(total) · \(currentFile)"
        case .ready:
            return done >= total ? "解析完成，确认姓名与岗位方向后点「导入」" : "已停止解析，可导入已完成的条目"
        case .done:
            return summary
        }
    }

    private var footerText: String {
        switch phase {
        case .analyzing:
            return "解析阶段不写库，确认后才会建档"
        case .ready:
            return selectedCount == 0 ? "没有勾选可导入的条目" : "已勾选 \(selectedCount) 份 · 关闭窗口不会写入任何数据"
        case .importing:
            return "正在写入本机档案库与原文件目录"
        case .done:
            return "可关窗，回到列表按「岗位方向」筛选"
        }
    }

    private var selectedCount: Int {
        rows.filter { $0.canImport }.count
    }

    private var directionSummary: String {
        let counts = Dictionary(grouping: rows, by: { $0.position }).mapValues { $0.count }
        guard !counts.isEmpty else { return "" }
        let order = ResumePosition.directions.filter { counts[$0] != nil }
        return order.map { "\($0) \(counts[$0] ?? 0)" }.joined(separator: " · ")
    }

    // MARK: 解析

    @MainActor
    private func analyzeAll() async {
        guard phase == .analyzing else { return }
        total = rows.count
        done = 0
        for index in rows.indices {
            if stopRequested || Task.isCancelled { break }
            rows[index].state = .parsing
            currentFile = rows[index].fileName
            let url = rows[index].url
            let analysis = await Task.detached(priority: .userInitiated) {
                ResumeBatchAnalyzer.analyze(url: url)
            }.value
            if Task.isCancelled { return }

            rows[index].apply(analysis)
            if rows[index].state == .ready,
               store.candidateFiles.contains(where: { f in
                   // 同名 + 同大小才算已导入过：不同文件夹里都叫「简历.pdf」的两个人不能被误跳过
                   guard f.fileName == rows[index].fileName else { return false }
                   return rows[index].size == 0 || f.size == 0 || f.size == rows[index].size
               }) {
                rows[index].include = false
                rows[index].message = "同名附件已导入过，默认跳过；要重导请手动勾选"
            }
            done = index + 1
        }
        currentFile = ""
        phase = .ready
        if stopRequested {
            summary = "已停止解析，可导入已完成的条目"
        } else {
            let failed = rows.filter { $0.state == .failed }.count
            let detected = rows.filter { $0.positionSource != "未识别" }.count
            summary = "解析完成 \(rows.count) 份 · 识别岗位 \(detected) 份" + (failed > 0 ? " · \(failed) 份无法解析" : "")
        }
    }

    // MARK: 导入

    @MainActor
    private func importAll() async {
        let targetIndexes = rows.indices.filter { rows[$0].canImport }
        guard !targetIndexes.isEmpty else { return }
        stopRequested = false   // 解析阶段点过「停止」不应连带把导入也停掉
        phase = .importing
        total = targetIndexes.count
        done = 0
        summary = ""
        var ok = 0
        var failed = 0

        for (step, index) in targetIndexes.enumerated() {
            if stopRequested || Task.isCancelled { break }
            currentFile = rows[index].fileName
            let row = rows[index]
            var tags = row.positionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if tags == row.position { tags = "" }
            let candidateId = store.importCandidate(
                name: row.name, position: row.position, phone: row.phone, email: row.email,
                years: row.years, tags: tags, resumeText: row.text, fileURL: row.url)
            if let candidateId {
                rows[index].state = .imported
                rows[index].include = false
                rows[index].message = "已建档"
                if firstImportedId == 0 { firstImportedId = candidateId }
                ok += 1
            } else {
                rows[index].state = .failed
                rows[index].include = false
                rows[index].message = "复制附件失败，未建档"
                failed += 1
            }
            done = step + 1
            summary = "已导入 \(ok) 份" + (failed > 0 ? "，\(failed) 份失败" : "")
        }

        currentFile = ""
        phase = .done
        let stopped = stopRequested || Task.isCancelled
        summary = "已导入 \(ok) 份" + (failed > 0 ? "，\(failed) 份失败" : "") + (stopped ? "（中途停止）" : "")
        if firstImportedId > 0 { onImported(firstImportedId) }
    }
}
