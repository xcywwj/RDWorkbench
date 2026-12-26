package cloud.xcy.workbench.kb.service;

import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.kb.domain.KbChunk;
import cloud.xcy.workbench.kb.domain.KbDocument;
import cloud.xcy.workbench.kb.dto.SearchCmd;
import cloud.xcy.workbench.kb.embedding.EmbeddingClient;
import cloud.xcy.workbench.kb.index.KbSearchIndex;
import cloud.xcy.workbench.kb.mapper.KbChunkMapper;
import cloud.xcy.workbench.kb.mapper.KbDocumentMapper;
import cloud.xcy.workbench.kb.vo.ChunkHit;
import cloud.xcy.workbench.kb.vo.SearchHitVO;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * 本地单机版：Lucene 做关键词 BM25 + 向量 HNSW，RRF 融合（与在线版同一套排序算法）。
 * 没有 embedding Key / 调用失败时，只有关键词一路（自然降级）。
 */
@Service
@RequiredArgsConstructor
public class KbSearchService {

    private static final int DEFAULT_TOP_K = 10;
    private static final int MAX_TOP_K = 50;
    private static final int RRF_K = 60;

    private final KbSearchIndex index;
    private final KbChunkMapper chunkMapper;
    private final KbDocumentMapper documentMapper;
    private final CurrentUser currentUser;
    private final EmbeddingClient embeddingClient;

    public List<SearchHitVO> search(SearchCmd cmd) {
        if (!StringUtils.hasText(cmd.query())) {
            return List.of();
        }
        int topK = cmd.topK() == null ? DEFAULT_TOP_K : Math.min(Math.max(cmd.topK(), 1), MAX_TOP_K);
        return searchInOrg(currentUser.orgId(), cmd.projectId(), cmd.query().trim(), topK);
    }

    /** 不依赖登录上下文（Agent 工具在后台线程里调用）。 */
    public List<SearchHitVO> searchInOrg(long orgId, Long projectId, String query, int topK) {
        if (!StringUtils.hasText(query)) {
            return List.of();
        }
        int k = Math.min(Math.max(topK, 1), MAX_TOP_K);
        List<Long> keywordHits = index.keywordSearch(orgId, projectId, query, k * 2);
        float[] queryVector = embeddingClient.embed(query);
        List<Long> vectorHits = queryVector == null
                ? List.of()
                : index.vectorSearch(orgId, projectId, queryVector, k * 2);

        Map<Long, Double> scores = new LinkedHashMap<>();
        for (int i = 0; i < keywordHits.size(); i++) {
            scores.merge(keywordHits.get(i), 1.0 / (RRF_K + i + 1), Double::sum);
        }
        for (int i = 0; i < vectorHits.size(); i++) {
            scores.merge(vectorHits.get(i), 1.0 / (RRF_K + i + 1), Double::sum);
        }
        if (scores.isEmpty()) {
            return List.of();
        }
        List<Map.Entry<Long, Double>> ranked = new ArrayList<>(scores.entrySet());
        ranked.sort((a, b) -> Double.compare(b.getValue(), a.getValue()));

        List<KbChunk> chunks = chunkMapper.selectBatchIds(
                ranked.stream().limit(k).map(Map.Entry::getKey).toList());
        Map<Long, KbChunk> chunkById = new HashMap<>();
        Set<Long> documentIds = new HashSet<>();
        for (KbChunk chunk : chunks) {
            chunkById.put(chunk.getId(), chunk);
            if (chunk.getDocumentId() != null) {
                documentIds.add(chunk.getDocumentId());
            }
        }
        Map<Long, String> titleById = new HashMap<>();
        if (!documentIds.isEmpty()) {
            for (KbDocument document : documentMapper.selectBatchIds(documentIds)) {
                titleById.put(document.getId(), document.getTitle());
            }
        }

        List<SearchHitVO> hits = new ArrayList<>();
        for (Map.Entry<Long, Double> entry : ranked) {
            if (hits.size() >= k) {
                break;
            }
            KbChunk chunk = chunkById.get(entry.getKey());
            if (chunk == null) {
                continue;
            }
            ChunkHit hit = new ChunkHit(chunk.getId(), chunk.getDocumentId(),
                    titleById.getOrDefault(chunk.getDocumentId(), ""), chunk.getContent(), entry.getValue());
            hits.add(SearchHitVO.of(hit, entry.getValue()));
        }
        return hits;
    }
}
