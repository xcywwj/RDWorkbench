ALTER TABLE events ADD COLUMN type VARCHAR(24) NOT NULL DEFAULT '日程';

CREATE TABLE work_notifications (
    id          BIGSERIAL PRIMARY KEY,
    org_id      BIGINT NOT NULL,
    user_id     BIGINT NOT NULL,
    kind        VARCHAR(24) NOT NULL,
    target_id   BIGINT NOT NULL,
    occurrence  VARCHAR(64) NOT NULL,
    title       VARCHAR(255) NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    read_at     TIMESTAMPTZ,
    expires_at  TIMESTAMPTZ NOT NULL,
    push_at     TIMESTAMPTZ,
    next_try_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    attempts    INT NOT NULL DEFAULT 0,
    UNIQUE (org_id, user_id, kind, target_id, occurrence)
);
CREATE INDEX idx_work_notifications_inbox ON work_notifications (org_id, user_id, id DESC);
CREATE INDEX idx_work_notifications_push ON work_notifications (next_try_at) WHERE push_at IS NULL;
