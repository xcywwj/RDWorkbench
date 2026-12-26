-- V5：知识库多源语料（员工沟通、AI 记忆）
CREATE TABLE talks (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL DEFAULT 1,
    member_id  BIGINT       NOT NULL DEFAULT 0,
    title      VARCHAR(255) NOT NULL DEFAULT '',
    content    TEXT         NOT NULL DEFAULT '',
    talk_date  DATE,
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_talks_org_date ON talks (org_id, talk_date DESC);

CREATE TABLE memories (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL DEFAULT 1,
    kind       VARCHAR(32)  NOT NULL DEFAULT 'fact',
    content    TEXT         NOT NULL DEFAULT '',
    source     VARCHAR(64)  NOT NULL DEFAULT 'manual',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_memories_org ON memories (org_id);
