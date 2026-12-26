-- V27：确认卡回执链接（执行成功后直达业务对象）
ALTER TABLE agent_confirmations ADD COLUMN IF NOT EXISTS result_ref VARCHAR(32) NOT NULL DEFAULT '';
ALTER TABLE agent_confirmations ADD COLUMN IF NOT EXISTS result_id BIGINT NOT NULL DEFAULT 0;
