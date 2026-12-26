-- V10：简历模块、设置存储、定时任务（本地数据在线化的基础）
CREATE TABLE candidates (
    id           BIGSERIAL PRIMARY KEY,
    org_id       BIGINT       NOT NULL DEFAULT 1,
    name         VARCHAR(64)  NOT NULL DEFAULT '',
    position     VARCHAR(128) NOT NULL DEFAULT '',
    phone        VARCHAR(32)  NOT NULL DEFAULT '',
    email        VARCHAR(128) NOT NULL DEFAULT '',
    source       VARCHAR(32)  NOT NULL DEFAULT '',
    status       VARCHAR(32)  NOT NULL DEFAULT '待筛选',
    years        VARCHAR(32)  NOT NULL DEFAULT '',
    expect       VARCHAR(64)  NOT NULL DEFAULT '',
    rating       INT          NOT NULL DEFAULT 0,
    tags         VARCHAR(255) NOT NULL DEFAULT '',
    resume_text  TEXT         NOT NULL DEFAULT '',
    note         TEXT         NOT NULL DEFAULT '',
    ai_report    TEXT         NOT NULL DEFAULT '',
    interview_at VARCHAR(32)  NOT NULL DEFAULT '',
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at   TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_candidates_org ON candidates (org_id, updated_at DESC);

CREATE TABLE jobs (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL DEFAULT 1,
    title      VARCHAR(128) NOT NULL DEFAULT '',
    dept       VARCHAR(64)  NOT NULL DEFAULT '',
    level      VARCHAR(32)  NOT NULL DEFAULT '',
    headcount  INT          NOT NULL DEFAULT 1,
    location   VARCHAR(64)  NOT NULL DEFAULT '',
    salary     VARCHAR(64)  NOT NULL DEFAULT '',
    status     VARCHAR(32)  NOT NULL DEFAULT '招聘中',
    jd         TEXT         NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_jobs_org ON jobs (org_id, updated_at DESC);

CREATE TABLE candidate_screens (
    id               BIGSERIAL PRIMARY KEY,
    org_id           BIGINT      NOT NULL DEFAULT 1,
    candidate_id     BIGINT      NOT NULL,
    job_id           BIGINT      NOT NULL DEFAULT 0,
    report           TEXT        NOT NULL DEFAULT '',
    score            INT         NOT NULL DEFAULT 0,
    verdict          VARCHAR(32) NOT NULL DEFAULT '',
    interview_report TEXT        NOT NULL DEFAULT '',
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_screens_candidate ON candidate_screens (candidate_id);

CREATE TABLE candidate_interview_qa (
    id           BIGSERIAL PRIMARY KEY,
    org_id       BIGINT      NOT NULL DEFAULT 1,
    candidate_id BIGINT      NOT NULL,
    job_id       BIGINT      NOT NULL DEFAULT 0,
    question     TEXT        NOT NULL DEFAULT '',
    answer       TEXT        NOT NULL DEFAULT '',
    hint         TEXT        NOT NULL DEFAULT '',
    sort         INT         NOT NULL DEFAULT 0,
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_qa_candidate ON candidate_interview_qa (candidate_id, sort);

CREATE TABLE candidate_files (
    id           BIGSERIAL PRIMARY KEY,
    org_id       BIGINT       NOT NULL DEFAULT 1,
    candidate_id BIGINT       NOT NULL,
    file_name    VARCHAR(255) NOT NULL DEFAULT '',
    rel_path     VARCHAR(512) NOT NULL DEFAULT '',
    kind         VARCHAR(32)  NOT NULL DEFAULT '',
    size         BIGINT       NOT NULL DEFAULT 0,
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_candidate_files ON candidate_files (candidate_id);

-- 设置：按工作空间 + 作用域存 key/value，客户端后续全部读库
CREATE TABLE sys_setting (
    id         BIGSERIAL PRIMARY KEY,
    org_id     BIGINT       NOT NULL DEFAULT 1,
    scope      VARCHAR(32)  NOT NULL DEFAULT 'client',
    skey       VARCHAR(128) NOT NULL,
    svalue     TEXT         NOT NULL DEFAULT '',
    updated_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uk_sys_setting ON sys_setting (org_id, scope, skey);

-- 定时任务：后端调度（单机用 Spring @Scheduled 扫描，不引 xxl-job）
CREATE TABLE scheduled_job (
    id           BIGSERIAL PRIMARY KEY,
    org_id       BIGINT       NOT NULL DEFAULT 1,
    name         VARCHAR(128) NOT NULL DEFAULT '',
    handler      VARCHAR(64)  NOT NULL,
    cron_expr    VARCHAR(64)  NOT NULL DEFAULT '0 */30 * * * *',
    enabled      INT          NOT NULL DEFAULT 1,
    last_run_at  TIMESTAMPTZ,
    last_status  VARCHAR(16)  NOT NULL DEFAULT '',
    last_error   VARCHAR(512) NOT NULL DEFAULT '',
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at   TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE scheduled_run (
    id         BIGSERIAL PRIMARY KEY,
    job_id     BIGINT      NOT NULL,
    org_id     BIGINT      NOT NULL DEFAULT 1,
    status     VARCHAR(16) NOT NULL DEFAULT 'ok',
    message    VARCHAR(512) NOT NULL DEFAULT '',
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at TIMESTAMPTZ
);
CREATE INDEX idx_scheduled_run_job ON scheduled_run (job_id, started_at DESC);
