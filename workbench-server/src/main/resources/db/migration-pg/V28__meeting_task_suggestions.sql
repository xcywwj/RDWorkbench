-- V28：会议结束 → 管家主动给出「新增任务」建议
-- 建议复用 proactive_proposal（kind=meeting_task），payload 存结构化任务字段，采纳时建任务。
ALTER TABLE proactive_proposal ADD COLUMN IF NOT EXISTS payload TEXT NOT NULL DEFAULT '';

-- 每份会议纪要（按 minutes 内容哈希）只让模型分析一次，重新保存相同内容不重复调用
CREATE TABLE IF NOT EXISTS meeting_insight (
    id           BIGSERIAL PRIMARY KEY,
    org_id       BIGINT      NOT NULL,
    meeting_id   BIGINT      NOT NULL,
    minutes_hash VARCHAR(64) NOT NULL,
    status       VARCHAR(16) NOT NULL DEFAULT 'done',
    suggestions  INTEGER     NOT NULL DEFAULT 0,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (meeting_id, minutes_hash)
);
CREATE INDEX IF NOT EXISTS idx_meeting_insight_org ON meeting_insight (org_id, meeting_id);
