-- V4：kb_chunk.metadata 改 TEXT，避免 MyBatis 写 jsonb 需要额外的类型处理器
ALTER TABLE kb_chunk ALTER COLUMN metadata TYPE TEXT USING metadata::text;
ALTER TABLE kb_chunk ALTER COLUMN metadata SET DEFAULT '{}';
