import SwiftUI

// 设置 → 外部集成：知识库 embedding 配置（服务端 embedding_config）。
// 不填 Key 时只有关键词 BM25；填了方舟 Key 后，知识库检索就是「BM25 ∪ Lucene HNSW → RRF」。
struct KbEmbeddingConfigCard: View {
    @EnvironmentObject var remote: RemoteSession

    @State private var enabled = false
    @State private var baseURL = ""
    @State private var model = ""
    @State private var dimensions = "1024"
    @State private var apiKey = ""
    @State private var hasKey = false
    @State private var chunks = 0
    @State private var embedded = 0
    @State private var ready = false
    @State private var message = ""
    @State private var saving = false
    @State private var testing = false
    @State private var reindexing = false
    @State private var loaded = false

    var body: some View {
        V3SettingsCard("知识库 · 向量检索", subtitle: "本地 Lucene 索引（HNSW + BM25）。不配 Key 只走关键词；配了方舟 Key 就启用向量召回") {
            HStack(spacing: 12) {
                Toggle("启用向量检索", isOn: $enabled)
                Spacer()
                Label(stateText, systemImage: ready ? "checkmark.seal" : "exclamationmark.triangle")
                    .font(DSFont.caption)
                    .foregroundStyle(ready ? DSColor.textSecondary : .orange)
            }

            HStack(spacing: 10) {
                TextField("服务地址，如 https://ark.cn-beijing.volces.com/api/v3", text: $baseURL)
                    .wbTextField()
                TextField("模型", text: $model)
                    .wbTextField()
                    .frame(width: 250)
            }

            HStack(spacing: 10) {
                SecureField(hasKey ? "API Key（已配置，留空不修改）" : "API Key", text: $apiKey)
                    .wbTextField()
                TextField("维度", text: $dimensions)
                    .wbTextField()
                    .frame(width: 80)
            }

            HStack(spacing: 10) {
                V3Button(saving ? "保存中…" : "保存", kind: .primary) { save() }
                    .disabled(saving || testing || reindexing || !remote.isLoggedIn)
                V3Button(testing ? "测试中…" : "测试连接", kind: .secondary) { test() }
                    .disabled(saving || testing || reindexing || !remote.isLoggedIn)
                V3Button(reindexing ? "重建中…" : "重建向量索引", kind: .secondary) { reindex() }
                    .disabled(saving || testing || reindexing || !remote.isLoggedIn)
                Spacer()
                Text("已向量化 \(embedded) / \(chunks) 条")
                    .font(V3Font.caption)
                    .foregroundStyle(V3Color.text3)
            }

            if !message.isEmpty {
                Text(message).font(V3Font.caption).foregroundStyle(V3Color.text3)
            }
        }
        .task { await load() }
    }

    private var stateText: String {
        if ready { return "向量检索已就绪" }
        if enabled { return "已启用但配置不完整" }
        return "未启用（只做关键词 BM25）"
    }

    private func apply(_ cfg: RemoteKbEmbeddingConfig) {
        enabled = cfg.enabled ?? false
        baseURL = cfg.baseUrl ?? ""
        model = cfg.model ?? ""
        dimensions = String(cfg.dimensions ?? 1024)
        hasKey = cfg.hasApiKey ?? false
        ready = cfg.ready ?? false
        chunks = cfg.chunks ?? 0
        embedded = cfg.embedded ?? 0
    }

    private func load() async {
        guard !loaded, remote.isLoggedIn else { return }
        loaded = true
        if let cfg = await remote.kbEmbeddingConfig() { apply(cfg) }
    }

    private func save() {
        saving = true
        message = ""
        Task {
            do {
                let cfg = try await remote.saveKbEmbeddingConfig(
                    enabled: enabled, baseUrl: baseURL, model: model,
                    dimensions: Int(dimensions) ?? 1024, apiKey: apiKey)
                apply(cfg)
                apiKey = ""
                message = "已保存。若更换了模型或维度，请点「重建向量索引」"
            } catch {
                message = "保存失败：\(error.localizedDescription)"
            }
            saving = false
        }
    }

    private func test() {
        testing = true
        message = ""
        Task {
            do {
                let dims = try await remote.testKbEmbedding()
                message = "连接成功，返回 \(dims) 维向量"
            } catch {
                message = "连接失败：\(error.localizedDescription)"
            }
            testing = false
        }
    }

    private func reindex() {
        reindexing = true
        message = ""
        Task {
            do {
                let n = try await remote.reindexKbAll()
                if let cfg = await remote.kbEmbeddingConfig() { apply(cfg) }
                message = "已重建 \(n) 篇文档的切片与向量"
            } catch {
                message = "重建失败：\(error.localizedDescription)"
            }
            reindexing = false
        }
    }
}
