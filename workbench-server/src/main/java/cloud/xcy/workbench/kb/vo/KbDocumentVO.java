package cloud.xcy.workbench.kb.vo;

import cloud.xcy.workbench.kb.domain.KbDocument;

import java.time.OffsetDateTime;

public record KbDocumentVO(Long id, String title, String kind, String tags, String content,
                           String sourceType, Long sourceId, Integer status, Long version,
                           Long projectId, String fileName, String mime, Long fileSize,
                           OffsetDateTime updatedAt) {

    public static KbDocumentVO of(KbDocument entity, boolean full) {
        String body = entity.getContent() == null ? "" : entity.getContent();
        if (!full && body.length() > 200) {
            body = body.substring(0, 200) + "…";
        }
        return new KbDocumentVO(entity.getId(), entity.getTitle(), entity.getKind(), entity.getTags(), body,
                entity.getSourceType(), entity.getSourceId(), entity.getStatus(), entity.getVersion(),
                entity.getProjectId(), entity.getFileName() == null ? "" : entity.getFileName(),
                entity.getMime() == null ? "" : entity.getMime(),
                entity.getFileSize() == null ? 0L : entity.getFileSize(),
                entity.getUpdatedAt());
    }
}
