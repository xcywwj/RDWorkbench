CREATE TABLE mail_watch_feedback (
    org_id BIGINT NOT NULL,
    sender TEXT NOT NULL,
    subject TEXT NOT NULL,
    important BOOLEAN NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (org_id, sender, subject)
);
