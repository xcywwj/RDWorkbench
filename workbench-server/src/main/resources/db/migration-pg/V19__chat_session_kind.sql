-- V19：区分「用户对话」与「归档会话」（晨报 / 每日工作总结）
-- 归档会话只追加报告，不做上下文压缩，也不参与对话摘要
ALTER TABLE chat_sessions ADD COLUMN IF NOT EXISTS kind VARCHAR(16) NOT NULL DEFAULT 'chat';
UPDATE chat_sessions SET kind = 'archive' WHERE title IN ('晨报', '每日工作总结');
