-- V20：HMS Push Kit 设备 token（按 deviceId 覆盖，登录用户与组织随之上报）
CREATE TABLE push_tokens (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL,
    user_id    BIGINT       NOT NULL,
    device_id  VARCHAR(64)  NOT NULL,
    token      VARCHAR(512) NOT NULL,
    platform   VARCHAR(16)  NOT NULL DEFAULT 'harmony',
    enabled    SMALLINT     NOT NULL DEFAULT 1,
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uk_push_tokens_device ON push_tokens (device_id);
CREATE INDEX idx_push_tokens_user ON push_tokens (org_id, user_id);
