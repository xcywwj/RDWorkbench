package cloud.xcy.workbench.kb.index;

import cloud.xcy.workbench.kb.domain.KbChunk;
import cloud.xcy.workbench.kb.domain.KbDocument;
import cloud.xcy.workbench.kb.mapper.KbChunkMapper;
import cloud.xcy.workbench.kb.mapper.KbDocumentMapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.nio.file.Path;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

class KbSearchIndexTest {

    @TempDir
    Path tempDir;

    @Test
    void keywordAndVectorSearchFollowFilters() {
        KbChunkMapper chunkMapper = mock(KbChunkMapper.class);
        KbDocumentMapper documentMapper = mock(KbDocumentMapper.class);

        KbDocument document = new KbDocument();
        document.setId(1L);
        document.setTitle("向量数据库选型");
        when(documentMapper.selectById(1L)).thenReturn(document);

        KbChunk hnsw = chunk(1L, "Lucene 的 HNSW 做向量检索，BM25 做中文关键词检索", 7L);
        KbChunk mail = chunk(2L, "邮件服务器 IMAP 配置与 SMTP 发信", null);
        float[] e1 = unit(0);
        float[] e2 = unit(1);
        hnsw.setEmbedding(VectorCodec.toBytes(e1));
        mail.setEmbedding(VectorCodec.toBytes(e2));
        when(chunkMapper.selectList(any())).thenReturn(List.of(hnsw, mail));

        KbSearchIndex index = new KbSearchIndex(chunkMapper, documentMapper,
                tempDir.resolve("kb-index").toString());
        try {
            index.indexDocument(1L);

            List<Long> keyword = index.keywordSearch(1L, null, "向量检索", 10);
            assertFalse(keyword.isEmpty());
            assertEquals(1L, keyword.get(0));

            List<Long> vector = index.vectorSearch(1L, null, e1, 2);
            assertEquals(List.of(1L, 2L), vector);

            assertEquals(List.of(1L), index.vectorSearch(1L, 7L, e1, 2));
            assertEquals(List.of(1L), index.vectorSearch(1L, 7L, e2, 2)); // 过滤后只剩 1L（HNSW 不设相似度阈值）
            assertTrue(index.keywordSearch(1L, 7L, "邮件", 10).isEmpty());
        } finally {
            index.close();
        }
    }

    private static KbChunk chunk(long id, String content, Long projectId) {
        KbChunk c = new KbChunk();
        c.setId(id);
        c.setOrgId(1L);
        c.setDocumentId(1L);
        c.setProjectId(projectId);
        c.setSeq((int) id);
        c.setContent(content);
        c.setTokenCount(content.length());
        return c;
    }

    private static float[] unit(int index) {
        float[] v = new float[1024];
        v[index] = 1.0f;
        return v;
    }
}
