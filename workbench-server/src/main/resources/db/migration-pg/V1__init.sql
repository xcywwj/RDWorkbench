-- V1：认证、组织、核心工作域
-- 约定：金额/进度用 int，时间用 timestamptz，业务日期用 date，布尔用 boolean

CREATE TABLE orgs (
    id            BIGSERIAL PRIMARY KEY,
    name          VARCHAR(64)  NOT NULL,
    kind          VARCHAR(16)  NOT NULL DEFAULT 'personal',
    note          VARCHAR(255) NOT NULL DEFAULT '',
    sort          INT          NOT NULL DEFAULT 0,
    enabled       BOOLEAN      NOT NULL DEFAULT TRUE,
    owner_user_id BIGINT,
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT now()
);

INSERT INTO orgs (id, name, kind, note)
VALUES (1, '个人', 'personal', '默认工作空间')
ON CONFLICT (id) DO NOTHING;
SELECT setval('orgs_id_seq', (SELECT COALESCE(MAX(id), 1) FROM orgs));

CREATE TABLE sys_user (
    id            BIGSERIAL PRIMARY KEY,
    username      VARCHAR(64)  NOT NULL,
    password_hash VARCHAR(100) NOT NULL,
    nickname      VARCHAR(64)  NOT NULL DEFAULT '',
    avatar        VARCHAR(512) NOT NULL DEFAULT '',
    status        SMALLINT     NOT NULL DEFAULT 1,
    org_id        BIGINT       NOT NULL DEFAULT 1,
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uk_sys_user_username ON sys_user (username);
CREATE INDEX idx_sys_user_org ON sys_user (org_id);

CREATE TABLE sys_role (
    id         BIGSERIAL PRIMARY KEY,
    code       VARCHAR(32) NOT NULL,
    name       VARCHAR(64) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uk_sys_role_code ON sys_role (code);

INSERT INTO sys_role (code, name) VALUES
    ('OWNER', '所有者'),
    ('ADMIN', '管理员'),
    ('MEMBER', '成员')
ON CONFLICT DO NOTHING;

CREATE TABLE sys_user_role (
    user_id BIGINT NOT NULL,
    role_id BIGINT NOT NULL,
    PRIMARY KEY (user_id, role_id)
);

CREATE TABLE sys_device (
    id             BIGSERIAL PRIMARY KEY,
    user_id        BIGINT      NOT NULL,
    client_type    VARCHAR(16) NOT NULL,
    device_name    VARCHAR(128) NOT NULL DEFAULT '',
    last_seen      TIMESTAMPTZ NOT NULL DEFAULT now(),
    status         SMALLINT    NOT NULL DEFAULT 1,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uk_sys_device_user_client ON sys_device (user_id, client_type);

CREATE TABLE sys_login_log (
    id          BIGSERIAL PRIMARY KEY,
    user_id     BIGINT,
    username    VARCHAR(64)  NOT NULL DEFAULT '',
    client_type VARCHAR(16)  NOT NULL DEFAULT '',
    ip          VARCHAR(64)  NOT NULL DEFAULT '',
    user_agent  VARCHAR(512) NOT NULL DEFAULT '',
    success     BOOLEAN      NOT NULL,
    message     VARCHAR(255) NOT NULL DEFAULT '',
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_sys_login_log_user_time ON sys_login_log (user_id, created_at DESC);

CREATE TABLE projects (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL,
    name       VARCHAR(128) NOT NULL,
    summary    VARCHAR(1024) NOT NULL DEFAULT '',
    status     VARCHAR(32)  NOT NULL DEFAULT '进行中',
    owner      VARCHAR(64)  NOT NULL DEFAULT '',
    progress   INT          NOT NULL DEFAULT 0,
    start_date DATE,
    due_date   DATE,
    risk       VARCHAR(512) NOT NULL DEFAULT '',
    repo_ids   VARCHAR(512) NOT NULL DEFAULT '',
    version    BIGINT       NOT NULL DEFAULT 0,
    deleted    BOOLEAN      NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_projects_org_status ON projects (org_id, status) WHERE deleted = FALSE;

CREATE TABLE tasks (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL,
    project_id BIGINT       NOT NULL DEFAULT 0,
    title      VARCHAR(255) NOT NULL,
    detail     TEXT         NOT NULL DEFAULT '',
    assignee   VARCHAR(64)  NOT NULL DEFAULT '',
    status     VARCHAR(32)  NOT NULL DEFAULT '待办',
    priority   VARCHAR(16)  NOT NULL DEFAULT '中',
    due_date   DATE,
    sort       INT          NOT NULL DEFAULT 0,
    version    BIGINT       NOT NULL DEFAULT 0,
    deleted    BOOLEAN      NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_tasks_org_status ON tasks (org_id, status) WHERE deleted = FALSE;
CREATE INDEX idx_tasks_project ON tasks (project_id) WHERE deleted = FALSE;

CREATE TABLE members (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL,
    name       VARCHAR(64)  NOT NULL,
    role       VARCHAR(64)  NOT NULL DEFAULT '',
    email      VARCHAR(128) NOT NULL DEFAULT '',
    status     VARCHAR(32)  NOT NULL DEFAULT '在岗',
    load       INT          NOT NULL DEFAULT 0,
    note       VARCHAR(512) NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_members_org ON members (org_id);

CREATE TABLE reports (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT      NOT NULL,
    member_id   BIGINT      NOT NULL DEFAULT 0,
    kind        VARCHAR(32) NOT NULL DEFAULT '',
    title       VARCHAR(255) NOT NULL DEFAULT '',
    content     TEXT        NOT NULL DEFAULT '',
    report_date DATE,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_reports_org_date ON reports (org_id, report_date DESC);

CREATE TABLE meetings (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL,
    title      VARCHAR(255) NOT NULL,
    meet_date  DATE,
    attendees  VARCHAR(512) NOT NULL DEFAULT '',
    minutes    TEXT         NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_meetings_org_date ON meetings (org_id, meet_date DESC);

CREATE TABLE events (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL,
    title      VARCHAR(255) NOT NULL,
    start_at   TIMESTAMPTZ,
    end_at     TIMESTAMPTZ,
    note       VARCHAR(1024) NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_events_org_start ON events (org_id, start_at);

CREATE TABLE change_log (
    seq        BIGSERIAL PRIMARY KEY,
    org_id     BIGINT      NOT NULL,
    entity     VARCHAR(40) NOT NULL,
    entity_id  BIGINT      NOT NULL,
    op         CHAR(1)     NOT NULL,
    version    BIGINT      NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_change_log_org_seq ON change_log (org_id, seq);

CREATE TABLE audit_log (
    id         BIGSERIAL PRIMARY KEY,
    user_id    BIGINT,
    action     VARCHAR(64) NOT NULL,
    target     VARCHAR(128) NOT NULL DEFAULT '',
    detail     JSONB       NOT NULL DEFAULT '{}'::jsonb,
    ip         VARCHAR(64) NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_audit_log_user_time ON audit_log (user_id, created_at DESC);
