package cloud.xcy.workbench.kb.vo;

public record SearchHitVO(Long chunkId, Long documentId, String title, String snippet, double score) {

    public static SearchHitVO from(ChunkHit hit) {
        return of(hit, hit.score() == null ? 0 : hit.score());
    }

    public static SearchHitVO of(ChunkHit hit, double score) {
        String content = hit.content() == null ? "" : hit.content();
        if (content.length() > 300) {
            content = content.substring(0, 300) + "…";
        }
        return new SearchHitVO(hit.chunkId(), hit.documentId(), hit.title(), content, score);
    }
}
