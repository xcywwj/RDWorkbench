-- V9：设备执行器（客户端注册 + 服务端下发任务）
CREATE TABLE devices (
    id           BIGSERIAL PRIMARY KEY,
    org_id       BIGINT       NOT NULL,
    device_id    VARCHAR(64)  NOT NULL,
    name         VARCHAR(128) NOT NULL DEFAULT '',
    client_type  VARCHAR(16)  NOT NULL DEFAULT 'mac',
    capabilities VARCHAR(512) NOT NULL DEFAULT '',
    status       SMALLINT     NOT NULL DEFAULT 1,
    last_seen    TIMESTAMPTZ,
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uk_devices_device_id ON devices (device_id);
CREATE INDEX idx_devices_org ON devices (org_id);

CREATE TABLE device_jobs (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT      NOT NULL,
    device_id   VARCHAR(64) NOT NULL,
    tool        VARCHAR(64) NOT NULL,
    arguments   TEXT        NOT NULL DEFAULT '{}',
    status      VARCHAR(16) NOT NULL DEFAULT 'pending',
    result      TEXT        NOT NULL DEFAULT '',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at TIMESTAMPTZ
);
CREATE INDEX idx_device_jobs_device ON device_jobs (device_id, created_at DESC);
CREATE INDEX idx_device_jobs_org ON device_jobs (org_id, created_at DESC);
