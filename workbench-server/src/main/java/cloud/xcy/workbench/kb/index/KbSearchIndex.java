package cloud.xcy.workbench.kb.index;

import cloud.xcy.workbench.kb.domain.KbChunk;
import cloud.xcy.workbench.kb.domain.KbDocument;
import cloud.xcy.workbench.kb.mapper.KbChunkMapper;
import cloud.xcy.workbench.kb.mapper.KbDocumentMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import jakarta.annotation.PreDestroy;
import lombok.extern.slf4j.Slf4j;
import org.apache.lucene.analysis.Analyzer;
import org.apache.lucene.analysis.cn.smart.SmartChineseAnalyzer;
import org.apache.lucene.document.Document;
import org.apache.lucene.document.Field;
import org.apache.lucene.document.KnnFloatVectorField;
import org.apache.lucene.document.StringField;
import org.apache.lucene.document.TextField;
import org.apache.lucene.index.DirectoryReader;
import org.apache.lucene.index.IndexWriter;
import org.apache.lucene.index.IndexWriterConfig;
import org.apache.lucene.index.StoredFields;
import org.apache.lucene.index.Term;
import org.apache.lucene.index.VectorSimilarityFunction;
import org.apache.lucene.search.BooleanClause;
import org.apache.lucene.search.BooleanQuery;
import org.apache.lucene.search.BoostQuery;
import org.apache.lucene.search.IndexSearcher;
import org.apache.lucene.search.KnnFloatVectorQuery;
import org.apache.lucene.search.Query;
import org.apache.lucene.search.ScoreDoc;
import org.apache.lucene.search.TermQuery;
import org.apache.lucene.search.TopDocs;
import org.apache.lucene.store.Directory;
import org.apache.lucene.store.FSDirectory;
import org.apache.lucene.util.QueryBuilder;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.context.event.EventListener;
import org.springframework.stereotype.Component;
import org.springframework.util.StringUtils;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * 本地单机版的知识库索引（取代在线版的 pgvector + pg_trgm）。
 *
 * 一个 Lucene 索引同时承担：
 *  - 关键词 BM25（SmartChineseAnalyzer 中文分词，title 加权 2 倍）
 *  - 向量 HNSW（KnnFloatVectorQuery，COSINE，带 org/project filter）
 *
 * SQLite 是唯一真源（kb_chunk.embedding BLOB 存 float32 原始向量）；
 * 本索引是派生数据：启动时如果文档数对不上会从 SQLite 全量重建，不重新调 embedding。
 */
@Slf4j
@Component
public class KbSearchIndex {

    private static final String F_CHUNK_ID = "chunkId";
    private static final String F_DOCUMENT_ID = "documentId";
    private static final String F_ORG_ID = "orgId";
    private static final String F_PROJECT_ID = "projectId";
    private static final String F_TITLE = "title";
    private static final String F_CONTENT = "content";
    private static final String F_VECTOR = "vector";
    private static final int VECTOR_DIM = 1024;

    private final KbChunkMapper chunkMapper;
    private final KbDocumentMapper documentMapper;
    private final Analyzer analyzer = new SmartChineseAnalyzer();
    private final Directory directory;
    private final IndexWriter writer;

    public KbSearchIndex(KbChunkMapper chunkMapper, KbDocumentMapper documentMapper,
                         @Value("${wb.knowledge.index-dir:./local-data/index/kb}") String indexDir) {
        this.chunkMapper = chunkMapper;
        this.documentMapper = documentMapper;
        try {
            Path path = Path.of(indexDir);
            Files.createDirectories(path);
            this.directory = FSDirectory.open(path);
            IndexWriterConfig config = new IndexWriterConfig(analyzer);
            config.setOpenMode(IndexWriterConfig.OpenMode.CREATE_OR_APPEND);
            this.writer = new IndexWriter(directory, config);
        } catch (IOException e) {
            throw new UncheckedIOException("无法打开知识库 Lucene 索引目录: " + indexDir, e);
        }
    }

    /** 启动时对账：SQLite 切片数 ≠ 索引文档数 → 从 SQLite 的 embedding BLOB 全量重建。 */
    @EventListener(ApplicationReadyEvent.class)
    public void bootstrap() {
        try {
            long chunkCount = chunkMapper.selectCount(null);
            int docCount;
            try (DirectoryReader reader = DirectoryReader.open(writer)) {
                docCount = reader.numDocs();
            }
            if (chunkCount != docCount) {
                log.info("KB Lucene index out of sync (chunks={}, docs={}), rebuilding from SQLite", chunkCount, docCount);
                rebuildFromDb();
            } else {
                log.info("KB Lucene index ready: {} docs", docCount);
            }
        } catch (Exception e) {
            log.warn("KB Lucene index bootstrap failed: {}", e.toString());
        }
    }

    public synchronized void rebuildFromDb() {
        try {
            writer.deleteAll();
            Map<Long, String> titles = new HashMap<>();
            for (KbDocument doc : documentMapper.selectList(null)) {
                titles.put(doc.getId(), doc.getTitle());
            }
            List<KbChunk> chunks = chunkMapper.selectList(null);
            for (KbChunk chunk : chunks) {
                addChunk(titles.getOrDefault(chunk.getDocumentId(), ""), chunk);
            }
            writer.commit();
            log.info("KB Lucene index rebuilt: {} chunks", chunks.size());
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    /** 文档重建：删掉该文档旧切片，再从 SQLite 读最新切片加入索引（含 embedding BLOB）。 */
    public synchronized void indexDocument(long documentId) {
        try {
            writer.deleteDocuments(new Term(F_DOCUMENT_ID, Long.toString(documentId)));
            KbDocument document = documentMapper.selectById(documentId);
            String title = document == null || document.getTitle() == null ? "" : document.getTitle();
            List<KbChunk> chunks = chunkMapper.selectList(
                    Wrappers.<KbChunk>lambdaQuery().eq(KbChunk::getDocumentId, documentId));
            for (KbChunk chunk : chunks) {
                addChunk(title, chunk);
            }
            writer.commit();
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    public synchronized void deleteDocument(long documentId) {
        try {
            writer.deleteDocuments(new Term(F_DOCUMENT_ID, Long.toString(documentId)));
            writer.commit();
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    public List<Long> keywordSearch(long orgId, Long projectId, String query, int limit) {
        if (!StringUtils.hasText(query) || limit <= 0) {
            return List.of();
        }
        try (DirectoryReader reader = DirectoryReader.open(writer)) {
            QueryBuilder builder = new QueryBuilder(analyzer);
            Query contentQuery = builder.createBooleanQuery(F_CONTENT, query);
            Query titleQuery = builder.createBooleanQuery(F_TITLE, query);
            if (contentQuery == null && titleQuery == null) {
                return List.of();
            }
            // 注意：Lucene 的 SHOULD 子句在有 FILTER/MUST 兄弟时会变成可选。必须先单独组成
            // 「至少命中一个关键词」的文本子查询，再用 MUST 包住，否则 filter 会把不相关的文档也放进来。
            BooleanQuery.Builder text = new BooleanQuery.Builder();
            if (contentQuery != null) {
                text.add(contentQuery, BooleanClause.Occur.SHOULD);
            }
            if (titleQuery != null) {
                text.add(new BoostQuery(titleQuery, 2.0f), BooleanClause.Occur.SHOULD);
            }
            BooleanQuery.Builder bool = new BooleanQuery.Builder();
            bool.add(text.build(), BooleanClause.Occur.MUST);
            bool.add(filter(orgId, projectId), BooleanClause.Occur.FILTER);
            IndexSearcher searcher = new IndexSearcher(reader);
            TopDocs top = searcher.search(bool.build(), limit);
            return toChunkIds(searcher, top);
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    public List<Long> vectorSearch(long orgId, Long projectId, float[] vector, int limit) {
        if (vector == null || vector.length != VECTOR_DIM || limit <= 0) {
            return List.of();
        }
        try (DirectoryReader reader = DirectoryReader.open(writer)) {
            Query filter = filter(orgId, projectId);
            KnnFloatVectorQuery knn = new KnnFloatVectorQuery(F_VECTOR, vector, limit, filter);
            IndexSearcher searcher = new IndexSearcher(reader);
            TopDocs top = searcher.search(knn, limit);
            return toChunkIds(searcher, top);
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    private Query filter(long orgId, Long projectId) {
        BooleanQuery.Builder b = new BooleanQuery.Builder();
        b.add(new TermQuery(new Term(F_ORG_ID, Long.toString(orgId))), BooleanClause.Occur.FILTER);
        if (projectId != null) {
            b.add(new TermQuery(new Term(F_PROJECT_ID, Long.toString(projectId))), BooleanClause.Occur.FILTER);
        }
        return b.build();
    }

    private List<Long> toChunkIds(IndexSearcher searcher, TopDocs top) throws IOException {
        StoredFields storedFields = searcher.storedFields();
        List<Long> ids = new ArrayList<>(top.scoreDocs.length);
        for (ScoreDoc scoreDoc : top.scoreDocs) {
            Document doc = storedFields.document(scoreDoc.doc);
            String value = doc.get(F_CHUNK_ID);
            if (value != null) {
                ids.add(Long.parseLong(value));
            }
        }
        return ids;
    }

    private void addChunk(String title, KbChunk chunk) throws IOException {
        Document doc = new Document();
        doc.add(new StringField(F_CHUNK_ID, String.valueOf(chunk.getId()), Field.Store.YES));
        doc.add(new StringField(F_DOCUMENT_ID, String.valueOf(chunk.getDocumentId()), Field.Store.NO));
        doc.add(new StringField(F_ORG_ID, String.valueOf(chunk.getOrgId()), Field.Store.NO));
        if (chunk.getProjectId() != null) {
            doc.add(new StringField(F_PROJECT_ID, String.valueOf(chunk.getProjectId()), Field.Store.NO));
        }
        doc.add(new TextField(F_TITLE, title == null ? "" : title, Field.Store.NO));
        doc.add(new TextField(F_CONTENT, chunk.getContent() == null ? "" : chunk.getContent(), Field.Store.NO));
        float[] vector = VectorCodec.fromBytes(chunk.getEmbedding());
        if (vector != null && vector.length == VECTOR_DIM) {
            doc.add(new KnnFloatVectorField(F_VECTOR, vector, VectorSimilarityFunction.COSINE));
        }
        writer.addDocument(doc);
    }

    @PreDestroy
    public void close() {
        try {
            writer.close();
            directory.close();
            analyzer.close();
        } catch (IOException e) {
            log.warn("close KB Lucene index failed: {}", e.toString());
        }
    }
}
