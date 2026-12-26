package cloud.xcy.workbench.kb.service;

import cloud.xcy.workbench.kb.domain.Memory;
import cloud.xcy.workbench.kb.embedding.EmbeddingClient;
import cloud.xcy.workbench.kb.index.VectorCodec;
import cloud.xcy.workbench.kb.mapper.MemoryMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

import java.time.OffsetDateTime;
import java.util.List;
import java.util.concurrent.CompletableFuture;

/**
 * 长期记忆检索：优先语义召回（1024 维，单机版对 SQLite BLOB 做 Java 余弦排序），embedding 不可用/失败时降级关键词 LIKE。
 * query 为空时返回最近更新的记忆。召回会累计使用次数（last_used_at / use_count）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class MemoryRecallService {

    private final MemoryMapper memoryMapper;
    private final EmbeddingClient embeddingClient;
    private final JdbcTemplate db;

    public List<Memory> recall(Long orgId, String query, int limit) {
        int n = Math.min(Math.max(limit, 1), 20);
        if (orgId == null) {
            return List.of();
        }
        if (!StringUtils.hasText(query)) {
            return recent(orgId, n);
        }
        if (embeddingClient.enabled()) {
            float[] vec = embeddingClient.embed(query);
            if (vec != null) {
                try {
                    List<Memory> hits = vectorRecall(orgId, vec, n);
                    if (!hits.isEmpty()) {
                        touch(hits);
                        return hits;
                    }
                } catch (Exception ex) {
                    log.warn("memory vector recall failed, fallback to keyword: {}", ex.getMessage());
                }
            }
        }
        List<Memory> rows = memoryMapper.selectList(Wrappers.<Memory>lambdaQuery()
                .eq(Memory::getOrgId, orgId)
                .like(Memory::getContent, query)
                .and(w -> w.isNull(Memory::getExpiresAt)
                        .or().gt(Memory::getExpiresAt, OffsetDateTime.now()))
                .orderByDesc(Memory::getUpdatedAt)
                .last("limit " + n));
        touch(rows);
        return rows;
    }

    /** 单机版记忆量很小：取出该组织所有未过期且已有向量的记忆，在 Java 里按余弦相似度排序。 */
    private List<Memory> vectorRecall(long orgId, float[] queryVector, int n) {
        return memoryMapper.selectEmbedded(orgId).stream()
                .filter(m -> m.getEmbedding() != null && m.getEmbedding().length == queryVector.length * 4)
                .map(m -> java.util.Map.entry(m, VectorCodec.cosine(
                        VectorCodec.fromBytes(m.getEmbedding()), queryVector)))
                .filter(e -> e.getValue() > 0)
                .sorted((a, b) -> Double.compare(b.getValue(), a.getValue()))
                .limit(n)
                .map(java.util.Map.Entry::getKey)
                .toList();
    }

    private List<Memory> recent(Long orgId, int n) {
        return memoryMapper.selectList(Wrappers.<Memory>lambdaQuery()
                .eq(Memory::getOrgId, orgId)
                .and(w -> w.isNull(Memory::getExpiresAt)
                        .or().gt(Memory::getExpiresAt, OffsetDateTime.now()))
                .orderByDesc(Memory::getUpdatedAt)
                .last("limit " + n));
    }

    private void touch(List<Memory> rows) {
        for (Memory m : rows) {
            try {
                memoryMapper.touch(m.getId());
            } catch (Exception ignored) {
                // 统计失败不影响召回
            }
        }
    }

    /** 写入后异步生成向量（失败不影响落库，检索自动降级关键词）。 */
    public void embedAsync(Long id, String content) {
        if (id == null || embeddingClient == null || !embeddingClient.enabled()) {
            return;
        }
        CompletableFuture.runAsync(() -> embedNow(id, content));
    }

    public boolean embedNow(Long id, String content) {
        if (id == null || !embeddingClient.enabled()) {
            return false;
        }
        float[] vec = embeddingClient.embed(content);
        if (vec == null) {
            return false;
        }
        try {
            memoryMapper.updateEmbedding(id, VectorCodec.toBytes(vec));
            return true;
        } catch (Exception ex) {
            log.warn("memory embedding update failed id={}: {}", id, ex.getMessage());
            return false;
        }
    }

    /** 每分钟给还没有向量的历史记忆补向量（补齐旧记忆 / 反馈记忆）。 */
    @Scheduled(fixedDelay = 60_000L, initialDelay = 25_000L)
    public void backfillTick() {
        if (!embeddingClient.enabled()) {
            return;
        }
        try {
            List<Long> orgs = db.queryForList(
                    "SELECT DISTINCT org_id FROM memories WHERE embedding IS NULL LIMIT 20", Long.class);
            for (Long org : orgs) {
                embedMissing(org, 10);
            }
        } catch (Exception ex) {
            log.warn("memory embedding backfill failed: {}", ex.getMessage());
        }
    }

    /** 给历史里还没有向量的记忆补向量（可重复调用，只处理 embedding is null 的）。 */
    public int embedMissing(Long orgId, int limit) {
        if (!embeddingClient.enabled()) {
            return 0;
        }
        int done = 0;
        for (Long id : memoryMapper.idsWithoutEmbedding(orgId, Math.min(Math.max(limit, 1), 100))) {
            Memory m = memoryMapper.selectById(id);
            if (m != null && embedNow(id, m.getContent())) {
                done++;
            }
        }
        return done;
    }
}
