CREATE TABLE mail_watch_run (
    id BIGSERIAL PRIMARY KEY,
    org_id BIGINT NOT NULL,
    slot TIMESTAMPTZ NOT NULL,
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at TIMESTAMPTZ,
    status VARCHAR(16) NOT NULL,
    checked_count INT NOT NULL DEFAULT 0,
    important_count INT NOT NULL DEFAULT 0,
    summary TEXT NOT NULL DEFAULT '',
    UNIQUE (org_id, slot)
);

CREATE TABLE mail_watch_result (
    mail_id BIGINT PRIMARY KEY REFERENCES mails(id) ON DELETE CASCADE,
    run_id BIGINT NOT NULL REFERENCES mail_watch_run(id) ON DELETE CASCADE
);
