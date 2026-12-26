-- V14：AI 技能目录（服务端）
CREATE TABLE skill (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT       NOT NULL DEFAULT 1,
    slug        VARCHAR(64)  NOT NULL DEFAULT '',
    name        VARCHAR(128) NOT NULL DEFAULT '',
    summary     TEXT         NOT NULL DEFAULT '',
    when_to_use TEXT         NOT NULL DEFAULT '',
    steps       TEXT         NOT NULL DEFAULT '',
    source      VARCHAR(16)  NOT NULL DEFAULT 'manual',
    enabled     INT          NOT NULL DEFAULT 1,
    uses        INT          NOT NULL DEFAULT 0,
    scope       VARCHAR(16)  NOT NULL DEFAULT 'general',
    tools       TEXT         NOT NULL DEFAULT '',
    allow_local INT          NOT NULL DEFAULT 0,
    template    VARCHAR(64)  NOT NULL DEFAULT '',
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_skill_org ON skill (org_id, updated_at DESC);
