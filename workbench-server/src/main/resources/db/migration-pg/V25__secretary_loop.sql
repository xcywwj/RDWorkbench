-- V25：私人小秘书四段能力（记忆闭环 / 上下文 / 主动提议 / 建议出口）

-- ① 邮件值守规则：把用户的一次纠正泛化成可复用、可编辑的规则
CREATE TABLE IF NOT EXISTS mail_watch_rule (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT       NOT NULL,
    rule_text   TEXT         NOT NULL,
    match_kind  VARCHAR(24)  NOT NULL,
    match_value TEXT         NOT NULL,
    important   BOOLEAN      NOT NULL,
    enabled     BOOLEAN      NOT NULL DEFAULT TRUE,
    source      VARCHAR(24)  NOT NULL DEFAULT 'feedback',
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_mail_watch_rule_org ON mail_watch_rule (org_id, enabled);
CREATE UNIQUE INDEX IF NOT EXISTS uk_mail_watch_rule_match ON mail_watch_rule (org_id, match_kind, match_value);

-- 判断依据落到每封邮件，提醒里可以说清「按哪条规则判断」
ALTER TABLE mail_watch_result ADD COLUMN IF NOT EXISTS reason TEXT NOT NULL DEFAULT '';
ALTER TABLE mail_watch_result ADD COLUMN IF NOT EXISTS rule_id BIGINT;

-- ② 对话里的「秘书建议」卡片（可采纳 / 忽略）
CREATE TABLE IF NOT EXISTS agent_suggestions (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT      NOT NULL,
    user_id    BIGINT      NOT NULL,
    session_id BIGINT,
    text       TEXT        NOT NULL,
    action     TEXT        NOT NULL DEFAULT '',
    status     VARCHAR(16) NOT NULL DEFAULT 'open',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    decided_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_agent_suggestions_org_user ON agent_suggestions (org_id, user_id, id DESC);

-- ③ 主动提议：事件 → 判断 → 提议
CREATE TABLE IF NOT EXISTS proactive_proposal (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT       NOT NULL,
    user_id     BIGINT       NOT NULL,
    kind        VARCHAR(24)  NOT NULL,
    target_id   BIGINT       NOT NULL DEFAULT 0,
    title       VARCHAR(255) NOT NULL,
    why_now     TEXT         NOT NULL DEFAULT '',
    next_action TEXT         NOT NULL DEFAULT '',
    occurrence  VARCHAR(64)  NOT NULL DEFAULT '',
    status      VARCHAR(16)  NOT NULL DEFAULT 'open',
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    decided_at  TIMESTAMPTZ,
    UNIQUE (org_id, user_id, kind, target_id, occurrence)
);
CREATE INDEX IF NOT EXISTS idx_proactive_proposal_org_user ON proactive_proposal (org_id, user_id, status, id DESC);
