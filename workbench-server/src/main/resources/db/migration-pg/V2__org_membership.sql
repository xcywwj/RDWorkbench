-- V2：用户-组织成员关系 + 审计日志 detail 改文本（便于 MyBatis 直接写入 JSON 字符串）

CREATE TABLE sys_user_org (
    user_id    BIGINT      NOT NULL,
    org_id     BIGINT      NOT NULL,
    role       VARCHAR(16) NOT NULL DEFAULT 'MEMBER',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, org_id)
);

INSERT INTO sys_user_org (user_id, org_id, role)
SELECT id, org_id, 'OWNER' FROM sys_user
ON CONFLICT DO NOTHING;

ALTER TABLE audit_log ALTER COLUMN detail TYPE TEXT USING detail::text;
ALTER TABLE audit_log ALTER COLUMN detail SET DEFAULT '{}';
