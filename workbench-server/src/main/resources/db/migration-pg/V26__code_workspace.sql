-- V26：代码工作区（服务端存 Git 配置与目录档案，本机执行器实际执行）
-- 设计见 docs/code-workspace.md

CREATE TABLE IF NOT EXISTS code_repo (
    id                 BIGSERIAL PRIMARY KEY,
    org_id             BIGINT       NOT NULL,
    project_id         BIGINT,
    name               VARCHAR(200) NOT NULL,
    repo_url           VARCHAR(500) NOT NULL DEFAULT '',
    default_branch     VARCHAR(120) NOT NULL DEFAULT '',
    device_id          VARCHAR(64)  NOT NULL,
    local_path         TEXT         NOT NULL,
    build_cmd          TEXT         NOT NULL DEFAULT '',
    -- 本地目录状态：unknown 未检查 / ok 正常 / missing 目录不存在（需换目录）/ error 其他错误
    status             VARCHAR(16)  NOT NULL DEFAULT 'unknown',
    branch             VARCHAR(200) NOT NULL DEFAULT '',
    head_sha           VARCHAR(64)  NOT NULL DEFAULT '',
    head_subject       VARCHAR(500) NOT NULL DEFAULT '',
    dirty_count        INT          NOT NULL DEFAULT 0,
    ahead              INT          NOT NULL DEFAULT 0,
    behind             INT          NOT NULL DEFAULT 0,
    last_sync_at       TIMESTAMPTZ,
    last_sync_message  TEXT         NOT NULL DEFAULT '',
    last_build_at      TIMESTAMPTZ,
    last_build_ok      BOOLEAN,
    last_build_message TEXT         NOT NULL DEFAULT '',
    last_build_output  TEXT         NOT NULL DEFAULT '',
    ide_url            TEXT         NOT NULL DEFAULT '',
    ide_updated_at     TIMESTAMPTZ,
    version            BIGINT       NOT NULL DEFAULT 0,
    created_by         BIGINT,
    created_at         TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at         TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_code_repo_org ON code_repo (org_id, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_code_repo_project ON code_repo (project_id);

-- 目录档案：换目录时新增一条，旧目录保留为历史（active=false）
CREATE TABLE IF NOT EXISTS code_repo_dir (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL,
    repo_id    BIGINT       NOT NULL,
    device_id  VARCHAR(64)  NOT NULL,
    path       TEXT         NOT NULL,
    active     BOOLEAN      NOT NULL DEFAULT TRUE,
    added_at   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    retired_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_code_repo_dir_repo ON code_repo_dir (repo_id, active);
CREATE INDEX IF NOT EXISTS idx_code_repo_dir_org ON code_repo_dir (org_id);
