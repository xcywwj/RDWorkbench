-- V16：多租户安全加固
-- 1) 设备绑定用户，禁止按 device_id 抢占/改挂组织
-- 2) 审计日志补组织维度，避免跨租户查阅
-- 3) 确认卡补发起用户，避免同组织内代批

ALTER TABLE devices ADD COLUMN IF NOT EXISTS owner_user_id BIGINT;
CREATE INDEX IF NOT EXISTS idx_devices_owner ON devices (owner_user_id);

ALTER TABLE audit_log ADD COLUMN IF NOT EXISTS org_id BIGINT NOT NULL DEFAULT 1;
CREATE INDEX IF NOT EXISTS idx_audit_log_org_time ON audit_log (org_id, created_at DESC);

ALTER TABLE agent_confirmations ADD COLUMN IF NOT EXISTS user_id BIGINT;
UPDATE agent_confirmations c
SET user_id = s.user_id
FROM chat_sessions s
WHERE c.session_id = s.id AND c.user_id IS NULL;
CREATE INDEX IF NOT EXISTS idx_agent_confirmations_user ON agent_confirmations (user_id, id DESC);

-- 登录失败日志用量大，补一个按时间清理的索引
CREATE INDEX IF NOT EXISTS idx_login_log_time ON sys_login_log (created_at DESC);
