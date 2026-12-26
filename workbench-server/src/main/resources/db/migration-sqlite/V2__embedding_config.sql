-- V2：本地单机版「知识库 / 向量检索」设置（替代在线版只能改环境变量的 embedding 配置）
CREATE TABLE embedding_config (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id      INTEGER NOT NULL DEFAULT 1,
    base_url    TEXT    NOT NULL DEFAULT '',
    model       TEXT    NOT NULL DEFAULT '',
    api_key_enc TEXT    NOT NULL DEFAULT '',
    path        TEXT    NOT NULL DEFAULT '/embeddings/multimodal',
    dimensions  INTEGER NOT NULL DEFAULT 1024,
    enabled     INTEGER NOT NULL DEFAULT 1,
    updated_at  TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);
CREATE UNIQUE INDEX uk_embedding_config_org ON embedding_config (org_id);
