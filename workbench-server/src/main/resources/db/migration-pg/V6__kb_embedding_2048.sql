-- V6：embedding 统一 1024 维（方舟 dimensions=1024，pgvector HNSW 上限 2000 维）
-- 表在 V3 已是 vector(1024)，这里只确保 HNSW 索引存在。
DROP INDEX IF EXISTS idx_kb_chunk_hnsw;
CREATE INDEX idx_kb_chunk_hnsw ON kb_chunk USING hnsw (embedding vector_cosine_ops)
    WITH (m = 16, ef_construction = 64);
