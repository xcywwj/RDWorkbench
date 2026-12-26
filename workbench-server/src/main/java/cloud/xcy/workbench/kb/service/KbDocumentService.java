package cloud.xcy.workbench.kb.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.kb.domain.KbChunk;
import cloud.xcy.workbench.kb.domain.KbDocument;
import cloud.xcy.workbench.kb.dto.KbDocumentDtos;
import cloud.xcy.workbench.kb.embedding.EmbeddingClient;
import cloud.xcy.workbench.kb.index.KbSearchIndex;
import cloud.xcy.workbench.kb.index.VectorCodec;
import cloud.xcy.workbench.kb.mapper.KbChunkMapper;
import cloud.xcy.workbench.kb.mapper.KbDocumentMapper;
import cloud.xcy.workbench.work.mapper.ProjectMapper;
import cloud.xcy.workbench.kb.vo.KbDocumentVO;
import cloud.xcy.workbench.kb.vo.KbStatsVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.OffsetDateTime;
import java.util.List;
import java.util.Objects;

@Slf4j
@Service
@RequiredArgsConstructor
public class KbDocumentService {

    private final KbDocumentMapper documentMapper;
    private final KbChunkMapper chunkMapper;
    private final CurrentUser currentUser;
    private final EmbeddingClient embeddingClient;
    private final ProjectMapper projectMapper;
    private final KbSearchIndex kbSearchIndex;

    /** 单文档最多切片数，防止一篇 20MB 文本生成几万片、把连接池和外部计费打满。 */
    private static final int MAX_CHUNKS = 2000;
    /** 超过该片数不再同步调用 embedding（仍可关键词检索），避免长事务里串行外部 IO。 */
    private static final int MAX_EMBED_CHUNKS = 200;
    private static final long MAX_TEXT_CONTENT = 5L * 1024 * 1024;
    private static final java.util.Set<String> SAFE_EXT = java.util.Set.of(
            "txt", "md", "markdown", "csv", "json", "log", "yml", "yaml", "sql", "xml", "html",
            "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "png", "jpg", "jpeg", "gif");

    @Value("${wb.knowledge.chunk-size:800}")
    private int chunkSize;

    @Value("${wb.knowledge.file-dir:${java.io.tmpdir}/wb-kb-files}")
    private String fileDir;

    public PageResult<KbDocumentVO> page(long page, long size, String kind, String keyword,
                                         Long projectId, boolean ownedOnly) {
        Page<KbDocument> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 100));
        LambdaQueryWrapper<KbDocument> wrapper = Wrappers.<KbDocument>lambdaQuery()
                .eq(KbDocument::getOrgId, currentUser.orgId())
                .eq(projectId != null, KbDocument::getProjectId, projectId)
                .isNotNull(ownedOnly && projectId == null, KbDocument::getProjectId)
                .eq(StringUtils.hasText(kind), KbDocument::getKind, kind)
                .and(StringUtils.hasText(keyword), w -> w
                        .like(KbDocument::getTitle, keyword)
                        .or()
                        .like(KbDocument::getTags, keyword))
                .orderByDesc(KbDocument::getUpdatedAt);
        return PageResult.of(documentMapper.selectPage(query, wrapper), doc -> KbDocumentVO.of(doc, false));
    }

    public KbDocumentVO get(Long id) {
        return KbDocumentVO.of(require(id), true);
    }

    @Transactional
    public KbDocumentVO create(KbDocumentDtos.Create cmd) {
        KbDocument document = new KbDocument();
        document.setOrgId(currentUser.orgId());
        document.setTitle(cmd.title());
        document.setKind(StringUtils.hasText(cmd.kind()) ? cmd.kind() : "doc");
        document.setTags(cmd.tags() == null ? "" : cmd.tags());
        document.setContent(truncateContent(cmd.content()));
        document.setSourceType(StringUtils.hasText(cmd.sourceType()) ? cmd.sourceType() : "manual");
        document.setSourceId(cmd.sourceId());
        document.setProjectId(requireProject(cmd.projectId()));
        document.setStatus(1);
        document.setVersion(0L);
        document.setDeleted(false);
        documentMapper.insert(document);
        index(document);
        return KbDocumentVO.of(document, true);
    }

    @Transactional
    public KbDocumentVO update(Long id, KbDocumentDtos.Update cmd) {
        KbDocument document = require(id);
        if (cmd.title() != null) {
            document.setTitle(cmd.title());
        }
        if (cmd.kind() != null) {
            document.setKind(cmd.kind());
        }
        if (cmd.tags() != null) {
            document.setTags(cmd.tags());
        }
        if (cmd.content() != null) {
            document.setContent(truncateContent(cmd.content()));
        }
        if (cmd.projectId() != null) {
            document.setProjectId(requireProject(cmd.projectId()));
        }
        documentMapper.updateById(document);
        index(document);
        return KbDocumentVO.of(documentMapper.selectById(id), true);
    }

    /**
     * 上传文件入库：文本类直接抽正文切片，二进制类先留档（正文待后续解析）。
     */
    @Transactional
    public KbDocumentVO upload(org.springframework.web.multipart.MultipartFile file, Long projectId,
                               String kind, String tags) throws java.io.IOException {
        String original = file.getOriginalFilename() == null ? "未命名文件" : file.getOriginalFilename();
        String ext = StringUtils.getFilenameExtension(original);
        String lower = ext == null ? "" : ext.toLowerCase();
        java.nio.file.Path dir = java.nio.file.Path.of(fileDir).resolve(String.valueOf(currentUser.orgId()));
        java.nio.file.Files.createDirectories(dir);
        String safeExt = SAFE_EXT.contains(lower) ? lower : "bin";
        String stored = java.util.UUID.randomUUID() + "." + safeExt;
        java.nio.file.Path target = dir.resolve(stored);
        file.transferTo(target);

        boolean text = java.util.Set.of("txt", "md", "markdown", "csv", "json", "log", "yml", "yaml", "sql", "xml", "html", "java", "py", "js", "ts", "swift")
                .contains(lower);
        String content = "";
        if (text && file.getSize() <= MAX_TEXT_CONTENT) {
            content = java.nio.file.Files.readString(target, java.nio.charset.StandardCharsets.UTF_8);
        }

        KbDocument document = new KbDocument();
        document.setOrgId(currentUser.orgId());
        document.setTitle(StringUtils.hasText(tags) ? tags : stripExt(original));
        document.setKind(StringUtils.hasText(kind) ? kind : "file");
        document.setTags("");
        document.setContent(content);
        document.setSourceType("upload");
        document.setProjectId(projectId);
        document.setFileName(original);
        document.setFilePath(target.toString());
        document.setFileSize(file.getSize());
        document.setMime(file.getContentType() == null ? "" : file.getContentType());
        document.setStatus(1);
        document.setVersion(0L);
        document.setDeleted(false);
        documentMapper.insert(document);
        index(document);
        return KbDocumentVO.of(document, true);
    }

    /** 调整文档归属：projectId 传 null 表示解除归属。 */
    @Transactional
    public KbDocumentVO setProject(Long id, Long projectId) {
        KbDocument document = require(id);
        document.setProjectId(requireProject(projectId));
        documentMapper.updateById(document);
        chunkMapper.deleteByDocument(id);
        index(document);
        return KbDocumentVO.of(documentMapper.selectById(id), true);
    }

    private static String stripExt(String name) {
        int dot = name.lastIndexOf('.');
        return dot > 0 ? name.substring(0, dot) : name;
    }

    @Transactional
    public void delete(Long id) {
        require(id);
        documentMapper.deleteById(id);
        chunkMapper.deleteByDocument(id);
        kbSearchIndex.deleteDocument(id);
    }

    /**
     * 重建切片：文档更新后旧切片立即失效，避免检索到旧内容。
     */
    @Transactional
    public KbDocumentVO reindex(Long id) {
        KbDocument document = require(id);
        index(document);
        return KbDocumentVO.of(document, true);
    }

    /**
     * 批量重建：接入 embedding 或调整切片策略后，用来补齐历史切片。
     */
    @Transactional
    public int reindexAll() {
        List<KbDocument> documents = documentMapper.selectList(Wrappers.<KbDocument>lambdaQuery()
                .eq(KbDocument::getOrgId, currentUser.orgId()));
        documents.forEach(this::index);
        return documents.size();
    }

    public KbStatsVO stats() {
        Long orgId = currentUser.orgId();
        Long documents = documentMapper.selectCount(Wrappers.<KbDocument>lambdaQuery()
                .eq(KbDocument::getOrgId, orgId));
        Long chunks = chunkMapper.selectCount(Wrappers.<KbChunk>lambdaQuery()
                .eq(KbChunk::getOrgId, orgId));
        return new KbStatsVO(documents == null ? 0 : documents, chunks == null ? 0 : chunks);
    }

    private void index(KbDocument document) {
        chunkMapper.deleteByDocument(document.getId());
        kbSearchIndex.deleteDocument(document.getId());
        String content = document.getContent();
        if (!StringUtils.hasText(content)) {
            return;
        }
        List<String> parts = KbTextSplitter.split(content, chunkSize);
        if (parts.size() > MAX_CHUNKS) {
            parts = parts.subList(0, MAX_CHUNKS);
            log.warn("kb document {} truncated to {} chunks", document.getId(), MAX_CHUNKS);
        }
        int seq = 0;
        for (String part : parts) {
            KbChunk chunk = new KbChunk();
            chunk.setOrgId(document.getOrgId());
            chunk.setDocumentId(document.getId());
            chunk.setProjectId(document.getProjectId());
            chunk.setSeq(seq++);
            chunk.setContent(part);
            chunk.setTokenCount(part.length());
            chunk.setMetadata("{}");
            chunk.setCreatedAt(OffsetDateTime.now());
            chunkMapper.insert(chunk);
            if (embeddingClient.enabled() && seq <= MAX_EMBED_CHUNKS) {
                float[] vector = embeddingClient.embed(part);
                if (vector != null) {
                    chunkMapper.updateEmbedding(chunk.getId(), VectorCodec.toBytes(vector));
                }
            }
        }
        // 切片 + embedding 都写完，再从 SQLite 读回来建 Lucene 索引（HNSW + BM25）
        kbSearchIndex.indexDocument(document.getId());
    }

    /**
     * 多源接入：按 source_type + source_id 幂等更新；内容未变跳过。
     */
    @Transactional
    public void upsertFromSource(Long orgId, String sourceType, Long sourceId, String title,
                                 String kind, String content) {
        // 显式传 orgId：定时任务/后台线程没有登录上下文，不能依赖 CurrentUser
        if (orgId == null) {
            throw new BizException(ErrorCode.BAD_REQUEST, "orgId 不能为空");
        }
        KbDocument existing = documentMapper.selectOne(Wrappers.<KbDocument>lambdaQuery()
                .eq(KbDocument::getOrgId, orgId)
                .eq(KbDocument::getSourceType, sourceType)
                .eq(KbDocument::getSourceId, sourceId)
                .last("limit 1"));
        String body = content == null ? "" : content;
        if (existing == null) {
            KbDocument document = new KbDocument();
            document.setOrgId(orgId);
            document.setTitle(title);
            document.setKind(kind);
            document.setTags("");
            document.setContent(body);
            document.setSourceType(sourceType);
            document.setSourceId(sourceId);
            document.setStatus(1);
            document.setVersion(0L);
            document.setDeleted(false);
            documentMapper.insert(document);
            index(document);
            return;
        }
        if (Objects.equals(existing.getTitle(), title) && Objects.equals(existing.getContent(), body)) {
            return;
        }
        existing.setTitle(title);
        existing.setKind(kind);
        existing.setContent(body);
        documentMapper.updateById(existing);
        index(existing);
    }

    /** 归属项目必须属于当前组织，0/null 表示不归属。 */
    private Long requireProject(Long projectId) {
        if (projectId == null || projectId <= 0) {
            return null;
        }
        boolean exists = projectMapper.selectCount(Wrappers.<cloud.xcy.workbench.work.domain.Project>lambdaQuery()
                .eq(cloud.xcy.workbench.work.domain.Project::getId, projectId)
                .eq(cloud.xcy.workbench.work.domain.Project::getOrgId, currentUser.orgId())) > 0;
        if (!exists) {
            throw BizException.notFound("项目");
        }
        return projectId;
    }

    private static String truncateContent(String content) {
        if (content == null) {
            return "";
        }
        return content.length() > MAX_TEXT_CONTENT ? content.substring(0, (int) MAX_TEXT_CONTENT) : content;
    }

    private KbDocument require(Long id) {
        KbDocument document = documentMapper.selectById(id);
        if (document == null) {
            throw BizException.notFound("文档");
        }
        if (!document.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return document;
    }
}
