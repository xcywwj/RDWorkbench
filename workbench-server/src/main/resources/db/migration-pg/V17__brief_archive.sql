-- V17：晨报 / 每日工作总结归档到两个固定会话
-- 同一份报告只归档一次，靠 report_id 唯一约束保证幂等
CREATE TABLE IF NOT EXISTS brief_archive (
    report_id  BIGINT      PRIMARY KEY,
    org_id     BIGINT      NOT NULL,
    session_id BIGINT      NOT NULL,
    message_id BIGINT      NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_brief_archive_org ON brief_archive (org_id, created_at DESC);
