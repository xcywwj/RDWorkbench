-- V12：AI 与飞书配置入库（加密），运行时从数据库读，不再依赖配置文件
CREATE TABLE ai_config (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT       NOT NULL DEFAULT 1,
    base_url    VARCHAR(255) NOT NULL DEFAULT '',
    model       VARCHAR(128) NOT NULL DEFAULT '',
    api_key_enc TEXT         NOT NULL DEFAULT '',
    enabled     INT          NOT NULL DEFAULT 1,
    updated_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uk_ai_config_org ON ai_config (org_id);

CREATE TABLE feishu_config (
    id              BIGSERIAL PRIMARY KEY,
    org_id          BIGINT       NOT NULL DEFAULT 1,
    app_id          VARCHAR(128) NOT NULL DEFAULT '',
    app_secret_enc  TEXT         NOT NULL DEFAULT '',
    chat_map        TEXT         NOT NULL DEFAULT '',
    enabled         INT          NOT NULL DEFAULT 0,
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uk_feishu_config_org ON feishu_config (org_id);
