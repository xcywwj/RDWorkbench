CREATE TABLE assistant_brief_run (
    org_id BIGINT NOT NULL,
    kind VARCHAR(16) NOT NULL,
    report_date DATE NOT NULL,
    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    report_id BIGINT REFERENCES reports(id) ON DELETE SET NULL,
    status VARCHAR(16) NOT NULL DEFAULT 'running',
    PRIMARY KEY (org_id, kind, report_date)
);
