-- V15：知识库文件归属项目 + 上传文件元信息
ALTER TABLE kb_document ADD COLUMN IF NOT EXISTS project_id BIGINT;
ALTER TABLE kb_document ADD COLUMN IF NOT EXISTS file_name VARCHAR(255) NOT NULL DEFAULT '';
ALTER TABLE kb_document ADD COLUMN IF NOT EXISTS file_path VARCHAR(512) NOT NULL DEFAULT '';
ALTER TABLE kb_document ADD COLUMN IF NOT EXISTS file_size BIGINT NOT NULL DEFAULT 0;
ALTER TABLE kb_document ADD COLUMN IF NOT EXISTS mime VARCHAR(128) NOT NULL DEFAULT '';

CREATE INDEX IF NOT EXISTS idx_kb_document_project ON kb_document (project_id) WHERE deleted = FALSE;

ALTER TABLE kb_chunk ADD COLUMN IF NOT EXISTS project_id BIGINT;
CREATE INDEX IF NOT EXISTS idx_kb_chunk_project ON kb_chunk (project_id);

UPDATE kb_chunk c SET project_id = d.project_id
FROM kb_document d WHERE c.document_id = d.id AND d.project_id IS NOT NULL;
