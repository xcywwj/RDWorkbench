-- V3：知识库（文档 + 切片 + 检索）
-- 设计：文档本体在 kb_document；切片与检索索引在 kb_chunk。
-- 日志/会议/员工沟通/AI 记忆后续用 source_type + source_id 引用原表，不重复存正文。

CREATE TABLE kb_document (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT       NOT NULL DEFAULT 1,
    title       VARCHAR(255) NOT NULL,
    kind        VARCHAR(32)  NOT NULL DEFAULT 'doc',      -- doc / tech / note / log / meeting / talk / memory
    tags        VARCHAR(512) NOT NULL DEFAULT '',
    content     TEXT         NOT NULL DEFAULT '',
    source_type VARCHAR(32)  NOT NULL DEFAULT 'manual',   -- manual / report / meeting / talk / memory
    source_id   BIGINT,
    status      SMALLINT     NOT NULL DEFAULT 1,          -- 1 就绪 / 0 索引中
    version     BIGINT       NOT NULL DEFAULT 0,
    deleted     BOOLEAN      NOT NULL DEFAULT FALSE,
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE INDEX idx_kb_document_org_kind ON kb_document (org_id, kind) WHERE deleted = FALSE;
CREATE INDEX idx_kb_document_title_trgm ON kb_document USING gin (title gin_trgm_ops);
CREATE INDEX idx_kb_document_content_trgm ON kb_document USING gin (content gin_trgm_ops);
CREATE INDEX idx_kb_document_source ON kb_document (source_type, source_id);

CREATE TABLE kb_chunk (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT    NOT NULL,
    document_id BIGINT    NOT NULL,
    seq         INT       NOT NULL,
    content     TEXT      NOT NULL,
    token_count INT       NOT NULL DEFAULT 0,
    embedding   vector(1024),
    metadata    JSONB     NOT NULL DEFAULT '{}'::jsonb,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_kb_chunk_document ON kb_chunk (document_id);
CREATE INDEX idx_kb_chunk_org ON kb_chunk (org_id);
CREATE INDEX idx_kb_chunk_content_trgm ON kb_chunk USING gin (content gin_trgm_ops);
-- 预留向量索引：接入 embedding 后直接可用
CREATE INDEX idx_kb_chunk_hnsw ON kb_chunk USING hnsw (embedding vector_cosine_ops)
    WITH (m = 16, ef_construction = 64);
