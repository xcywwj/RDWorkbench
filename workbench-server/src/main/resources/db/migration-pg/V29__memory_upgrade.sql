-- V29：管家记忆升级——语义召回（pgvector）+ 来源/置信度/时效 + 使用统计
ALTER TABLE memories ADD COLUMN IF NOT EXISTS source_type VARCHAR(24) NOT NULL DEFAULT '';
ALTER TABLE memories ADD COLUMN IF NOT EXISTS source_id BIGINT NOT NULL DEFAULT 0;
ALTER TABLE memories ADD COLUMN IF NOT EXISTS confidence REAL NOT NULL DEFAULT 1.0;
ALTER TABLE memories ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ;
ALTER TABLE memories ADD COLUMN IF NOT EXISTS last_used_at TIMESTAMPTZ;
ALTER TABLE memories ADD COLUMN IF NOT EXISTS use_count INT NOT NULL DEFAULT 0;
ALTER TABLE memories ADD COLUMN IF NOT EXISTS embedding vector(1024);
CREATE INDEX IF NOT EXISTS idx_memories_embedding_hnsw ON memories USING hnsw (embedding vector_cosine_ops);
CREATE INDEX IF NOT EXISTS idx_memories_org_kind ON memories (org_id, kind);
