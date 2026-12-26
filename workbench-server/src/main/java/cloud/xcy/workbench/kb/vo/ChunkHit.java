package cloud.xcy.workbench.kb.vo;

public record ChunkHit(Long chunkId, Long documentId, String title, String content, Double score) {
}
