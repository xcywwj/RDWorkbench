-- V13：邮箱草稿与定时发送队列（服务端）
CREATE TABLE mail_draft (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL DEFAULT 1,
    account_id BIGINT       NOT NULL DEFAULT 0,
    to_addr    VARCHAR(512) NOT NULL DEFAULT '',
    subject    VARCHAR(512) NOT NULL DEFAULT '',
    body       TEXT         NOT NULL DEFAULT '',
    tone       VARCHAR(16)  NOT NULL DEFAULT '正式',
    status     VARCHAR(16)  NOT NULL DEFAULT '草稿',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_mail_draft_org ON mail_draft (org_id, id DESC);

CREATE TABLE mail_outbox (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL DEFAULT 1,
    draft_id   BIGINT       NOT NULL DEFAULT 0,
    account_id BIGINT       NOT NULL DEFAULT 0,
    to_addr    VARCHAR(512) NOT NULL DEFAULT '',
    subject    VARCHAR(512) NOT NULL DEFAULT '',
    body       TEXT         NOT NULL DEFAULT '',
    send_at    TIMESTAMPTZ,
    status     VARCHAR(16)  NOT NULL DEFAULT '待发送',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_mail_outbox_org ON mail_outbox (org_id, id DESC);
