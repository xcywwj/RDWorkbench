-- V7：Agent 内核（会话、消息、运行记录）
CREATE TABLE chat_sessions (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL DEFAULT 1,
    user_id    BIGINT       NOT NULL,
    title      VARCHAR(255) NOT NULL DEFAULT '新会话',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_chat_sessions_org_user ON chat_sessions (org_id, user_id, updated_at DESC);

CREATE TABLE chat_messages (
    id         BIGSERIAL PRIMARY KEY,
    session_id BIGINT      NOT NULL,
    org_id     BIGINT      NOT NULL,
    role       VARCHAR(16) NOT NULL,
    content    TEXT        NOT NULL DEFAULT '',
    tokens     INT         NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_chat_messages_session ON chat_messages (session_id, id);

CREATE TABLE ai_runs (
    id                BIGSERIAL PRIMARY KEY,
    org_id            BIGINT      NOT NULL,
    session_id        BIGINT,
    model             VARCHAR(128) NOT NULL DEFAULT '',
    prompt_tokens     INT         NOT NULL DEFAULT 0,
    completion_tokens INT         NOT NULL DEFAULT 0,
    duration_ms       BIGINT      NOT NULL DEFAULT 0,
    status            VARCHAR(16) NOT NULL DEFAULT 'ok',
    error             VARCHAR(512) NOT NULL DEFAULT '',
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_ai_runs_org_time ON ai_runs (org_id, created_at DESC);
