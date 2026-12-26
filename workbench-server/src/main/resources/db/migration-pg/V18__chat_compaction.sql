-- V18：会话上下文压缩
-- 更早的消息被压缩成 summary，只保留最近的原文；summary_upto_id 记录已压缩到哪条
ALTER TABLE chat_sessions ADD COLUMN IF NOT EXISTS summary TEXT NOT NULL DEFAULT '';
ALTER TABLE chat_sessions ADD COLUMN IF NOT EXISTS summary_upto_id BIGINT NOT NULL DEFAULT 0;
