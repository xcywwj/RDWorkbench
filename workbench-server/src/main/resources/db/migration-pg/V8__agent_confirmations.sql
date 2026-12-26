-- V8：Agent 工具确认卡（写操作先落 pending，客户端确认后执行）
CREATE TABLE agent_confirmations (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT      NOT NULL,
    session_id  BIGINT      NOT NULL,
    tool_name   VARCHAR(64) NOT NULL,
    arguments   TEXT        NOT NULL DEFAULT '',
    status      VARCHAR(16) NOT NULL DEFAULT 'pending',
    result      TEXT        NOT NULL DEFAULT '',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    decided_at  TIMESTAMPTZ
);
CREATE INDEX idx_agent_confirmations_session ON agent_confirmations (session_id, status);
CREATE INDEX idx_agent_confirmations_org ON agent_confirmations (org_id, created_at DESC);
