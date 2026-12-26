-- RDWorkbench_lw · SQLite 初始 schema（由在线版 PostgreSQL V1–V29 合并而来，2026-12-25）
-- 真源 = 线上 workbench 库的实际结构（pg_dump 列/PK/索引）。PG 专有：去掉 gin/trgm/hnsw/vector；
-- 向量列 embedding 改成 BLOB（float32 LE），检索索引由 Lucene 提供（M2）。
-- 时间统一 TEXT（UTC，yyyy-MM-dd HH:mm:ss.SSS），由 SQLiteOffsetDateTimeTypeHandler 读写。


CREATE TABLE agent_confirmations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    session_id INTEGER NOT NULL,
    tool_name TEXT NOT NULL,
    arguments TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'pending',
    result TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    decided_at TEXT,
    user_id INTEGER,
    result_ref TEXT NOT NULL DEFAULT '',
    result_id INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE agent_suggestions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    user_id INTEGER NOT NULL,
    session_id INTEGER,
    text TEXT NOT NULL,
    action TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'open',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    decided_at TEXT
);

CREATE TABLE ai_config (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    base_url TEXT NOT NULL DEFAULT '',
    model TEXT NOT NULL DEFAULT '',
    api_key_enc TEXT NOT NULL DEFAULT '',
    enabled INTEGER NOT NULL DEFAULT 1,
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE ai_runs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    session_id INTEGER,
    model TEXT NOT NULL DEFAULT '',
    prompt_tokens INTEGER NOT NULL DEFAULT 0,
    completion_tokens INTEGER NOT NULL DEFAULT 0,
    duration_ms INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'ok',
    error TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE assistant_brief_run (
    org_id INTEGER NOT NULL,
    kind TEXT NOT NULL,
    report_date TEXT NOT NULL,
    started_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    report_id INTEGER REFERENCES reports(id) ON DELETE SET NULL,
    status TEXT NOT NULL DEFAULT 'running',
    PRIMARY KEY (org_id, kind, report_date)
);

CREATE TABLE audit_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER,
    action TEXT NOT NULL,
    target TEXT NOT NULL DEFAULT '',
    detail TEXT NOT NULL DEFAULT '{}',
    ip TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    org_id INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE brief_archive (
    report_id INTEGER NOT NULL,
    org_id INTEGER NOT NULL,
    session_id INTEGER NOT NULL,
    message_id INTEGER NOT NULL,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    PRIMARY KEY (report_id)
);

CREATE TABLE candidate_files (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    candidate_id INTEGER NOT NULL,
    file_name TEXT NOT NULL DEFAULT '',
    rel_path TEXT NOT NULL DEFAULT '',
    kind TEXT NOT NULL DEFAULT '',
    size INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE candidate_interview_qa (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    candidate_id INTEGER NOT NULL,
    job_id INTEGER NOT NULL DEFAULT 0,
    question TEXT NOT NULL DEFAULT '',
    answer TEXT NOT NULL DEFAULT '',
    hint TEXT NOT NULL DEFAULT '',
    sort INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE candidate_screens (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    candidate_id INTEGER NOT NULL,
    job_id INTEGER NOT NULL DEFAULT 0,
    report TEXT NOT NULL DEFAULT '',
    score INTEGER NOT NULL DEFAULT 0,
    verdict TEXT NOT NULL DEFAULT '',
    interview_report TEXT NOT NULL DEFAULT '',
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE candidates (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    name TEXT NOT NULL DEFAULT '',
    position TEXT NOT NULL DEFAULT '',
    phone TEXT NOT NULL DEFAULT '',
    email TEXT NOT NULL DEFAULT '',
    source TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT '待筛选',
    years TEXT NOT NULL DEFAULT '',
    expect TEXT NOT NULL DEFAULT '',
    rating INTEGER NOT NULL DEFAULT 0,
    tags TEXT NOT NULL DEFAULT '',
    resume_text TEXT NOT NULL DEFAULT '',
    note TEXT NOT NULL DEFAULT '',
    ai_report TEXT NOT NULL DEFAULT '',
    interview_at TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE change_log (
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    entity TEXT NOT NULL,
    entity_id INTEGER NOT NULL,
    op TEXT NOT NULL,
    version INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE chat_messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    session_id INTEGER NOT NULL,
    org_id INTEGER NOT NULL,
    role TEXT NOT NULL,
    content TEXT NOT NULL DEFAULT '',
    tokens INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE chat_sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    user_id INTEGER NOT NULL,
    title TEXT NOT NULL DEFAULT '新会话',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    summary TEXT NOT NULL DEFAULT '',
    summary_upto_id INTEGER NOT NULL DEFAULT 0,
    kind TEXT NOT NULL DEFAULT 'chat'
);

CREATE TABLE code_repo (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    project_id INTEGER,
    name TEXT NOT NULL,
    repo_url TEXT NOT NULL DEFAULT '',
    default_branch TEXT NOT NULL DEFAULT '',
    device_id TEXT NOT NULL,
    local_path TEXT NOT NULL,
    build_cmd TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'unknown',
    branch TEXT NOT NULL DEFAULT '',
    head_sha TEXT NOT NULL DEFAULT '',
    head_subject TEXT NOT NULL DEFAULT '',
    dirty_count INTEGER NOT NULL DEFAULT 0,
    ahead INTEGER NOT NULL DEFAULT 0,
    behind INTEGER NOT NULL DEFAULT 0,
    last_sync_at TEXT,
    last_sync_message TEXT NOT NULL DEFAULT '',
    last_build_at TEXT,
    last_build_ok INTEGER,
    last_build_message TEXT NOT NULL DEFAULT '',
    last_build_output TEXT NOT NULL DEFAULT '',
    ide_url TEXT NOT NULL DEFAULT '',
    ide_updated_at TEXT,
    version INTEGER NOT NULL DEFAULT 0,
    created_by INTEGER,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE code_repo_dir (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    repo_id INTEGER NOT NULL,
    device_id TEXT NOT NULL,
    path TEXT NOT NULL,
    active INTEGER NOT NULL DEFAULT 1,
    added_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    retired_at TEXT
);

CREATE TABLE device_jobs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    device_id TEXT NOT NULL,
    tool TEXT NOT NULL,
    arguments TEXT NOT NULL DEFAULT '{}',
    status TEXT NOT NULL DEFAULT 'pending',
    result TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    finished_at TEXT
);

CREATE TABLE devices (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    device_id TEXT NOT NULL,
    name TEXT NOT NULL DEFAULT '',
    client_type TEXT NOT NULL DEFAULT 'mac',
    capabilities TEXT NOT NULL DEFAULT '',
    status INTEGER NOT NULL DEFAULT 1,
    last_seen TEXT,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    owner_user_id INTEGER
);

CREATE TABLE events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    title TEXT NOT NULL,
    start_at TEXT,
    end_at TEXT,
    note TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    type TEXT NOT NULL DEFAULT '日程'
);

CREATE TABLE feishu_config (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    app_id TEXT NOT NULL DEFAULT '',
    app_secret_enc TEXT NOT NULL DEFAULT '',
    chat_map TEXT NOT NULL DEFAULT '',
    enabled INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE jobs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    title TEXT NOT NULL DEFAULT '',
    dept TEXT NOT NULL DEFAULT '',
    level TEXT NOT NULL DEFAULT '',
    headcount INTEGER NOT NULL DEFAULT 1,
    location TEXT NOT NULL DEFAULT '',
    salary TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT '招聘中',
    jd TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE kb_chunk (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    document_id INTEGER NOT NULL,
    seq INTEGER NOT NULL,
    content TEXT NOT NULL,
    token_count INTEGER NOT NULL DEFAULT 0,
    embedding BLOB,
    metadata TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    project_id INTEGER
);

CREATE TABLE kb_document (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    title TEXT NOT NULL,
    kind TEXT NOT NULL DEFAULT 'doc',
    tags TEXT NOT NULL DEFAULT '',
    content TEXT NOT NULL DEFAULT '',
    source_type TEXT NOT NULL DEFAULT 'manual',
    source_id INTEGER,
    status INTEGER NOT NULL DEFAULT 1,
    version INTEGER NOT NULL DEFAULT 0,
    deleted INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    project_id INTEGER,
    file_name TEXT NOT NULL DEFAULT '',
    file_path TEXT NOT NULL DEFAULT '',
    file_size INTEGER NOT NULL DEFAULT 0,
    mime TEXT NOT NULL DEFAULT ''
);

CREATE TABLE mail_account (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    provider TEXT NOT NULL DEFAULT '',
    address TEXT NOT NULL DEFAULT '',
    display_name TEXT NOT NULL DEFAULT '',
    enabled INTEGER NOT NULL DEFAULT 1,
    imap_host TEXT NOT NULL DEFAULT '',
    imap_port INTEGER NOT NULL DEFAULT 993,
    imap_tls INTEGER NOT NULL DEFAULT 1,
    imap_user TEXT NOT NULL DEFAULT '',
    imap_pass_enc TEXT NOT NULL DEFAULT '',
    smtp_host TEXT NOT NULL DEFAULT '',
    smtp_port INTEGER NOT NULL DEFAULT 465,
    smtp_tls INTEGER NOT NULL DEFAULT 1,
    smtp_user TEXT NOT NULL DEFAULT '',
    smtp_pass_enc TEXT NOT NULL DEFAULT '',
    sync_limit INTEGER NOT NULL DEFAULT 20,
    last_sync TEXT,
    last_error TEXT NOT NULL DEFAULT '',
    last_uid TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE mail_draft (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    account_id INTEGER NOT NULL DEFAULT 0,
    to_addr TEXT NOT NULL DEFAULT '',
    subject TEXT NOT NULL DEFAULT '',
    body TEXT NOT NULL DEFAULT '',
    tone TEXT NOT NULL DEFAULT '正式',
    status TEXT NOT NULL DEFAULT '草稿',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE mail_outbox (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    draft_id INTEGER NOT NULL DEFAULT 0,
    account_id INTEGER NOT NULL DEFAULT 0,
    to_addr TEXT NOT NULL DEFAULT '',
    subject TEXT NOT NULL DEFAULT '',
    body TEXT NOT NULL DEFAULT '',
    send_at TEXT,
    status TEXT NOT NULL DEFAULT '待发送',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE mail_watch_feedback (
    org_id INTEGER NOT NULL,
    sender TEXT NOT NULL,
    subject TEXT NOT NULL,
    important INTEGER NOT NULL,
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    PRIMARY KEY (org_id, sender, subject)
);

CREATE TABLE mail_watch_result (
    mail_id INTEGER NOT NULL REFERENCES mails(id) ON DELETE CASCADE,
    run_id INTEGER NOT NULL REFERENCES mail_watch_run(id) ON DELETE CASCADE,
    reason TEXT NOT NULL DEFAULT '',
    rule_id INTEGER,
    PRIMARY KEY (mail_id)
);

CREATE TABLE mail_watch_rule (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    rule_text TEXT NOT NULL,
    match_kind TEXT NOT NULL,
    match_value TEXT NOT NULL,
    important INTEGER NOT NULL,
    enabled INTEGER NOT NULL DEFAULT 1,
    source TEXT NOT NULL DEFAULT 'feedback',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE mail_watch_run (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    slot TEXT NOT NULL,
    started_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    finished_at TEXT,
    status TEXT NOT NULL,
    checked_count INTEGER NOT NULL DEFAULT 0,
    important_count INTEGER NOT NULL DEFAULT 0,
    summary TEXT NOT NULL DEFAULT ''
);

CREATE TABLE mails (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    account_id INTEGER NOT NULL,
    subject TEXT NOT NULL DEFAULT '',
    from_name TEXT NOT NULL DEFAULT '',
    from_addr TEXT NOT NULL DEFAULT '',
    to_addrs TEXT NOT NULL DEFAULT '',
    mail_date TEXT,
    body TEXT NOT NULL DEFAULT '',
    html_body TEXT NOT NULL DEFAULT '',
    folder TEXT NOT NULL DEFAULT '收件箱',
    is_read INTEGER NOT NULL DEFAULT 0,
    is_starred INTEGER NOT NULL DEFAULT 0,
    label TEXT NOT NULL DEFAULT '',
    uid TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE meeting_insight (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    meeting_id INTEGER NOT NULL,
    minutes_hash TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'done',
    suggestions INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE meetings (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    title TEXT NOT NULL,
    meet_date TEXT,
    attendees TEXT NOT NULL DEFAULT '',
    minutes TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE members (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    name TEXT NOT NULL,
    role TEXT NOT NULL DEFAULT '',
    email TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT '在岗',
    load INTEGER NOT NULL DEFAULT 0,
    note TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE memories (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    kind TEXT NOT NULL DEFAULT 'fact',
    content TEXT NOT NULL DEFAULT '',
    source TEXT NOT NULL DEFAULT 'manual',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    source_type TEXT NOT NULL DEFAULT '',
    source_id INTEGER NOT NULL DEFAULT 0,
    confidence REAL NOT NULL DEFAULT 1.0,
    expires_at TEXT,
    last_used_at TEXT,
    use_count INTEGER NOT NULL DEFAULT 0,
    embedding BLOB
);

CREATE TABLE orgs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    kind TEXT NOT NULL DEFAULT 'personal',
    note TEXT NOT NULL DEFAULT '',
    sort INTEGER NOT NULL DEFAULT 0,
    enabled INTEGER NOT NULL DEFAULT 1,
    owner_user_id INTEGER,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE proactive_proposal (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    user_id INTEGER NOT NULL,
    kind TEXT NOT NULL,
    target_id INTEGER NOT NULL DEFAULT 0,
    title TEXT NOT NULL,
    why_now TEXT NOT NULL DEFAULT '',
    next_action TEXT NOT NULL DEFAULT '',
    occurrence TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'open',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    decided_at TEXT,
    payload TEXT NOT NULL DEFAULT ''
);

CREATE TABLE projects (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    name TEXT NOT NULL,
    summary TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT '进行中',
    owner TEXT NOT NULL DEFAULT '',
    progress INTEGER NOT NULL DEFAULT 0,
    start_date TEXT,
    due_date TEXT,
    risk TEXT NOT NULL DEFAULT '',
    repo_ids TEXT NOT NULL DEFAULT '',
    version INTEGER NOT NULL DEFAULT 0,
    deleted INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE push_tokens (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    user_id INTEGER NOT NULL,
    device_id TEXT NOT NULL,
    token TEXT NOT NULL,
    platform TEXT NOT NULL DEFAULT 'harmony',
    enabled INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE reports (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    member_id INTEGER NOT NULL DEFAULT 0,
    kind TEXT NOT NULL DEFAULT '',
    title TEXT NOT NULL DEFAULT '',
    content TEXT NOT NULL DEFAULT '',
    report_date TEXT,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE scheduled_job (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    name TEXT NOT NULL DEFAULT '',
    handler TEXT NOT NULL,
    cron_expr TEXT NOT NULL DEFAULT '0 */30 * * * *',
    enabled INTEGER NOT NULL DEFAULT 1,
    last_run_at TEXT,
    last_status TEXT NOT NULL DEFAULT '',
    last_error TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE scheduled_run (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    job_id INTEGER NOT NULL,
    org_id INTEGER NOT NULL DEFAULT 1,
    status TEXT NOT NULL DEFAULT 'ok',
    message TEXT NOT NULL DEFAULT '',
    started_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    finished_at TEXT
);

CREATE TABLE skill (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    slug TEXT NOT NULL DEFAULT '',
    name TEXT NOT NULL DEFAULT '',
    summary TEXT NOT NULL DEFAULT '',
    when_to_use TEXT NOT NULL DEFAULT '',
    steps TEXT NOT NULL DEFAULT '',
    source TEXT NOT NULL DEFAULT 'manual',
    enabled INTEGER NOT NULL DEFAULT 1,
    uses INTEGER NOT NULL DEFAULT 0,
    scope TEXT NOT NULL DEFAULT 'general',
    tools TEXT NOT NULL DEFAULT '',
    allow_local INTEGER NOT NULL DEFAULT 0,
    template TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE sys_device (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    client_type TEXT NOT NULL,
    device_name TEXT NOT NULL DEFAULT '',
    last_seen TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    status INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE sys_login_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER,
    username TEXT NOT NULL DEFAULT '',
    client_type TEXT NOT NULL DEFAULT '',
    ip TEXT NOT NULL DEFAULT '',
    user_agent TEXT NOT NULL DEFAULT '',
    success INTEGER NOT NULL,
    message TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE sys_role (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    code TEXT NOT NULL,
    name TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE sys_setting (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    scope TEXT NOT NULL DEFAULT 'client',
    skey TEXT NOT NULL,
    svalue TEXT NOT NULL DEFAULT '',
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE sys_user (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    username TEXT NOT NULL,
    password_hash TEXT NOT NULL,
    nickname TEXT NOT NULL DEFAULT '',
    avatar TEXT NOT NULL DEFAULT '',
    status INTEGER NOT NULL DEFAULT 1,
    org_id INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE sys_user_org (
    user_id INTEGER NOT NULL,
    org_id INTEGER NOT NULL,
    role TEXT NOT NULL DEFAULT 'MEMBER',
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    PRIMARY KEY (user_id, org_id)
);

CREATE TABLE sys_user_role (
    user_id INTEGER NOT NULL,
    role_id INTEGER NOT NULL,
    PRIMARY KEY (user_id, role_id)
);

CREATE TABLE talks (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL DEFAULT 1,
    member_id INTEGER NOT NULL DEFAULT 0,
    title TEXT NOT NULL DEFAULT '',
    content TEXT NOT NULL DEFAULT '',
    talk_date TEXT,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE tasks (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    project_id INTEGER NOT NULL DEFAULT 0,
    title TEXT NOT NULL,
    detail TEXT NOT NULL DEFAULT '',
    assignee TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT '待办',
    priority TEXT NOT NULL DEFAULT '中',
    due_date TEXT,
    sort INTEGER NOT NULL DEFAULT 0,
    version INTEGER NOT NULL DEFAULT 0,
    deleted INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now'))
);

CREATE TABLE work_notifications (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    org_id INTEGER NOT NULL,
    user_id INTEGER NOT NULL,
    kind TEXT NOT NULL,
    target_id INTEGER NOT NULL,
    occurrence TEXT NOT NULL,
    title TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    read_at TEXT,
    expires_at TEXT NOT NULL,
    push_at TEXT,
    next_try_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%d %H:%M:%f','now')),
    attempts INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX idx_agent_confirmations_org ON agent_confirmations (org_id, created_at DESC);
CREATE INDEX idx_agent_confirmations_session ON agent_confirmations (session_id, status);
CREATE INDEX idx_agent_confirmations_user ON agent_confirmations (user_id, id DESC);
CREATE INDEX idx_agent_suggestions_org_user ON agent_suggestions (org_id, user_id, id DESC);
CREATE UNIQUE INDEX uk_ai_config_org ON ai_config (org_id);
CREATE INDEX idx_ai_runs_org_time ON ai_runs (org_id, created_at DESC);
CREATE INDEX idx_audit_log_org_time ON audit_log (org_id, created_at DESC);
CREATE INDEX idx_audit_log_user_time ON audit_log (user_id, created_at DESC);
CREATE INDEX idx_brief_archive_org ON brief_archive (org_id, created_at DESC);
CREATE INDEX idx_candidate_files ON candidate_files (candidate_id);
CREATE INDEX idx_qa_candidate ON candidate_interview_qa (candidate_id, sort);
CREATE INDEX idx_screens_candidate ON candidate_screens (candidate_id);
CREATE INDEX idx_candidates_org ON candidates (org_id, updated_at DESC);
CREATE INDEX idx_change_log_org_seq ON change_log (org_id, seq);
CREATE INDEX idx_chat_messages_session ON chat_messages (session_id, id);
CREATE INDEX idx_chat_sessions_org_user ON chat_sessions (org_id, user_id, updated_at DESC);
CREATE INDEX idx_code_repo_org ON code_repo (org_id, updated_at DESC);
CREATE INDEX idx_code_repo_project ON code_repo (project_id);
CREATE INDEX idx_code_repo_dir_org ON code_repo_dir (org_id);
CREATE INDEX idx_code_repo_dir_repo ON code_repo_dir (repo_id, active);
CREATE INDEX idx_device_jobs_device ON device_jobs (device_id, created_at DESC);
CREATE INDEX idx_device_jobs_org ON device_jobs (org_id, created_at DESC);
CREATE INDEX idx_devices_org ON devices (org_id);
CREATE INDEX idx_devices_owner ON devices (owner_user_id);
CREATE UNIQUE INDEX uk_devices_device_id ON devices (device_id);
CREATE INDEX idx_events_org_start ON events (org_id, start_at);
CREATE UNIQUE INDEX uk_feishu_config_org ON feishu_config (org_id);
CREATE INDEX idx_jobs_org ON jobs (org_id, updated_at DESC);
CREATE INDEX idx_kb_chunk_document ON kb_chunk (document_id);
CREATE INDEX idx_kb_chunk_org ON kb_chunk (org_id);
CREATE INDEX idx_kb_chunk_project ON kb_chunk (project_id);
CREATE INDEX idx_kb_document_org_kind ON kb_document (org_id, kind) WHERE (deleted = 0);
CREATE INDEX idx_kb_document_project ON kb_document (project_id) WHERE (deleted = 0);
CREATE INDEX idx_kb_document_source ON kb_document (source_type, source_id);
CREATE INDEX idx_mail_account_org ON mail_account (org_id);
CREATE INDEX idx_mail_draft_org ON mail_draft (org_id, id DESC);
CREATE INDEX idx_mail_outbox_org ON mail_outbox (org_id, id DESC);
CREATE INDEX idx_mail_watch_rule_org ON mail_watch_rule (org_id, enabled);
CREATE UNIQUE INDEX uk_mail_watch_rule_match ON mail_watch_rule (org_id, match_kind, match_value);
CREATE UNIQUE INDEX mail_watch_run_org_id_slot_key ON mail_watch_run (org_id, slot);
CREATE INDEX idx_mails_org_date ON mails (org_id, mail_date DESC);
CREATE UNIQUE INDEX uk_mails_uid ON mails (account_id, uid) WHERE (uid <> '');
CREATE INDEX idx_meeting_insight_org ON meeting_insight (org_id, meeting_id);
CREATE UNIQUE INDEX meeting_insight_meeting_id_minutes_hash_key ON meeting_insight (meeting_id, minutes_hash);
CREATE INDEX idx_meetings_org_date ON meetings (org_id, meet_date DESC);
CREATE INDEX idx_members_org ON members (org_id);
CREATE INDEX idx_memories_org ON memories (org_id);
CREATE INDEX idx_memories_org_kind ON memories (org_id, kind);
CREATE INDEX idx_proactive_proposal_org_user ON proactive_proposal (org_id, user_id, status, id DESC);
CREATE UNIQUE INDEX proactive_proposal_org_id_user_id_kind_target_id_occurrence_key ON proactive_proposal (org_id, user_id, kind, target_id, occurrence);
CREATE INDEX idx_projects_org_status ON projects (org_id, status) WHERE (deleted = 0);
CREATE INDEX idx_push_tokens_user ON push_tokens (org_id, user_id);
CREATE UNIQUE INDEX uk_push_tokens_device ON push_tokens (device_id);
CREATE INDEX idx_reports_org_date ON reports (org_id, report_date DESC);
CREATE INDEX idx_scheduled_run_job ON scheduled_run (job_id, started_at DESC);
CREATE INDEX idx_skill_org ON skill (org_id, updated_at DESC);
CREATE UNIQUE INDEX uk_sys_device_user_client ON sys_device (user_id, client_type);
CREATE INDEX idx_login_log_time ON sys_login_log (created_at DESC);
CREATE INDEX idx_sys_login_log_user_time ON sys_login_log (user_id, created_at DESC);
CREATE UNIQUE INDEX uk_sys_role_code ON sys_role (code);
CREATE UNIQUE INDEX uk_sys_setting ON sys_setting (org_id, scope, skey);
CREATE INDEX idx_sys_user_org ON sys_user (org_id);
CREATE UNIQUE INDEX uk_sys_user_username ON sys_user (username);
CREATE INDEX idx_talks_org_date ON talks (org_id, talk_date DESC);
CREATE INDEX idx_tasks_org_status ON tasks (org_id, status) WHERE (deleted = 0);
CREATE INDEX idx_tasks_project ON tasks (project_id) WHERE (deleted = 0);
CREATE INDEX idx_work_notifications_inbox ON work_notifications (org_id, user_id, id DESC);
CREATE INDEX idx_work_notifications_push ON work_notifications (next_try_at) WHERE (push_at IS NULL);
CREATE UNIQUE INDEX work_notifications_org_id_user_id_kind_target_id_occurrence_key ON work_notifications (org_id, user_id, kind, target_id, occurrence);

-- 种子数据：默认工作空间 + 3 个角色
INSERT INTO orgs (id, name, kind, note) VALUES (1, '个人', 'personal', '默认工作空间') ON CONFLICT (id) DO NOTHING;
INSERT INTO sys_role (code, name) VALUES ('OWNER', '所有者'), ('ADMIN', '管理员'), ('MEMBER', '成员') ON CONFLICT DO NOTHING;
