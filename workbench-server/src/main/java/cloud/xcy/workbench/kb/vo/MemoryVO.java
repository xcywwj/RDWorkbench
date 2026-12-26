package cloud.xcy.workbench.kb.vo;

import cloud.xcy.workbench.kb.domain.Memory;

import java.time.OffsetDateTime;

public record MemoryVO(Long id, String kind, String content, String source, OffsetDateTime updatedAt,
                       String sourceType, Long sourceId, Float confidence, OffsetDateTime expiresAt,
                       OffsetDateTime lastUsedAt, Integer useCount) {

    public static MemoryVO from(Memory entity) {
        return new MemoryVO(entity.getId(), entity.getKind(), entity.getContent(), entity.getSource(),
                entity.getUpdatedAt(),
                entity.getSourceType() == null ? "" : entity.getSourceType(),
                entity.getSourceId() == null ? 0L : entity.getSourceId(),
                entity.getConfidence() == null ? 1.0f : entity.getConfidence(),
                entity.getExpiresAt(), entity.getLastUsedAt(),
                entity.getUseCount() == null ? 0 : entity.getUseCount());
    }
}
