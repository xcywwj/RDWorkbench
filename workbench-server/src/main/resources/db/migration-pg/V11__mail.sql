-- V11：邮箱账户（凭据加密存服务端，服务端定时 IMAP 收信）与邮件
CREATE TABLE mail_account (
    id             BIGSERIAL PRIMARY KEY,
    org_id         BIGINT       NOT NULL DEFAULT 1,
    provider       VARCHAR(32)  NOT NULL DEFAULT '',
    address        VARCHAR(128) NOT NULL DEFAULT '',
    display_name   VARCHAR(64)  NOT NULL DEFAULT '',
    enabled        INT          NOT NULL DEFAULT 1,
    imap_host      VARCHAR(128) NOT NULL DEFAULT '',
    imap_port      INT          NOT NULL DEFAULT 993,
    imap_tls       INT          NOT NULL DEFAULT 1,
    imap_user      VARCHAR(128) NOT NULL DEFAULT '',
    imap_pass_enc  TEXT         NOT NULL DEFAULT '',
    smtp_host      VARCHAR(128) NOT NULL DEFAULT '',
    smtp_port      INT          NOT NULL DEFAULT 465,
    smtp_tls       INT          NOT NULL DEFAULT 1,
    smtp_user      VARCHAR(128) NOT NULL DEFAULT '',
    smtp_pass_enc  TEXT         NOT NULL DEFAULT '',
    sync_limit     INT          NOT NULL DEFAULT 20,
    last_sync      TIMESTAMPTZ,
    last_error     VARCHAR(512) NOT NULL DEFAULT '',
    last_uid       VARCHAR(64)  NOT NULL DEFAULT '',
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_mail_account_org ON mail_account (org_id);

CREATE TABLE mails (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL DEFAULT 1,
    account_id BIGINT       NOT NULL,
    subject    VARCHAR(512) NOT NULL DEFAULT '',
    from_name  VARCHAR(128) NOT NULL DEFAULT '',
    from_addr  VARCHAR(128) NOT NULL DEFAULT '',
    to_addrs   TEXT         NOT NULL DEFAULT '',
    mail_date  TIMESTAMPTZ,
    body       TEXT         NOT NULL DEFAULT '',
    html_body  TEXT         NOT NULL DEFAULT '',
    folder     VARCHAR(32)  NOT NULL DEFAULT '收件箱',
    is_read    INT          NOT NULL DEFAULT 0,
    is_starred INT          NOT NULL DEFAULT 0,
    label      VARCHAR(64)  NOT NULL DEFAULT '',
    uid        VARCHAR(64)  NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uk_mails_uid ON mails (account_id, uid) WHERE uid <> '';
CREATE INDEX idx_mails_org_date ON mails (org_id, mail_date DESC);
