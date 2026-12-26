#!/usr/bin/env python3
"""把 RDWorkbench 本地 SQLite 的简历/设置数据迁移到服务端。

用法：
  python3 scripts/migrate_sqlite.py --user admin --password admin123
  python3 scripts/migrate_sqlite.py --with-work        # 同时迁移项目/任务/成员（按名称去重）
  python3 scripts/migrate_sqlite.py --dry-run          # 只统计不写

说明：
- 简历按 clientId 建立本地 id → 服务端 id 映射，再迁面试问答与附件记录。
- 设置只迁非敏感项；值以 enc: 开头或 key 命中敏感名单的一律跳过（密钥不进服务端）。
- 项目/任务/成员按名称去重，避免与已有数据重复。
"""
import argparse
import json
import os
import sqlite3
import sys
import urllib.request

SENSITIVE_KEYS = {
    "ai_api_key", "feishu_app_secret", "pw_salt", "pw_hash",
    "mail_pass", "smtp_pass", "imap_pass",
}


def api(base, path, method="GET", body=None, token=None, timeout=90):
    data = None if body is None else json.dumps(body, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(base + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as ex:
        raise RuntimeError("HTTP %s: %s" % (ex.code, ex.read().decode("utf-8", "ignore")[:300]))
    if payload.get("code") != 0:
        raise RuntimeError("API 错误: %s" % payload.get("message"))
    return payload.get("data")


def connect(db_path):
    conn = sqlite3.connect(db_path)
    conn.row_factory = sqlite3.Row
    return conn


def migrate_resume(conn, base, token, dry):
    stats = {}

    rows = conn.execute("""SELECT id,name,position,phone,email,source,status,years,expect,rating,tags,
                                   resume_text,note,ai_report,interview_at FROM candidates""").fetchall()
    payload = [{
        "clientId": r["id"], "name": r["name"] or "", "position": r["position"] or "",
        "phone": r["phone"] or "", "email": r["email"] or "", "source": r["source"] or "",
        "status": r["status"] or "待筛选", "years": r["years"] or "", "expect": r["expect"] or "",
        "rating": r["rating"] or 0, "tags": r["tags"] or "", "resumeText": r["resume_text"] or "",
        "note": r["note"] or "", "aiReport": r["ai_report"] or "", "interviewAt": r["interview_at"] or "",
    } for r in rows]
    id_map = {}
    if payload and not dry:
        result = api(base, "/api/v1/resume/candidates/bulk", "POST", payload, token)
        id_map = {int(k): int(v) for k, v in (result.get("idMap") or {}).items()}
    stats["candidates"] = len(payload)

    jobs = conn.execute("""SELECT title,dept,level,headcount,location,salary,status,jd FROM jobs""").fetchall()
    job_payload = [{
        "title": j["title"] or "", "dept": j["dept"] or "", "level": j["level"] or "",
        "headcount": j["headcount"] or 1, "location": j["location"] or "",
        "salary": j["salary"] or "", "status": j["status"] or "招聘中", "jd": j["jd"] or "",
    } for j in jobs]
    if job_payload and not dry:
        api(base, "/api/v1/resume/jobs/bulk", "POST", job_payload, token)
    stats["jobs"] = len(job_payload)

    qa_rows = conn.execute("""SELECT candidate_id,job_id,question,answer,hint,sort
                              FROM candidate_interview_qa""").fetchall()
    qa_payload = []
    for q in qa_rows:
        new_id = id_map.get(q["candidate_id"])
        if not new_id:
            continue
        qa_payload.append({
            "clientCandidateId": new_id, "jobId": q["job_id"] or 0,
            "question": q["question"] or "", "answer": q["answer"] or "",
            "hint": q["hint"] or "", "sort": q["sort"] or 0,
        })
    if qa_payload and not dry:
        api(base, "/api/v1/resume/qa/bulk", "POST", qa_payload, token)
    stats["qa"] = len(qa_payload)

    file_rows = conn.execute("""SELECT candidate_id,file_name,rel_path,kind,size
                                FROM candidate_files""").fetchall()
    file_payload = []
    for f in file_rows:
        new_id = id_map.get(f["candidate_id"])
        if not new_id:
            continue
        file_payload.append({
            "clientCandidateId": new_id, "fileName": f["file_name"] or "",
            "relPath": f["rel_path"] or "", "kind": f["kind"] or "", "size": f["size"] or 0,
        })
    if file_payload and not dry:
        api(base, "/api/v1/resume/files/bulk", "POST", file_payload, token)
    stats["files"] = len(file_payload)
    return stats


def migrate_settings(conn, base, token, dry):
    items = {}
    skipped = []
    for row in conn.execute("SELECT key, value FROM meta").fetchall():
        key, value = row["key"], row["value"]
        if key in SENSITIVE_KEYS or (value or "").startswith("enc:"):
            skipped.append(key)
            continue
        items[key] = value if value is not None else ""
    if items and not dry:
        api(base, "/api/v1/settings/bulk", "POST", {"scope": "client", "items": items}, token)
    return {"settings": len(items), "skippedSensitive": skipped}


def migrate_work(conn, base, token, dry):
    stats = {}
    if dry:
        return {
            "projects": conn.execute("SELECT COUNT(*) FROM projects").fetchone()[0],
            "tasks": conn.execute("SELECT COUNT(*) FROM tasks").fetchone()[0],
            "members": conn.execute("SELECT COUNT(*) FROM members").fetchone()[0],
        }
    existing_projects = {p["name"] for p in (api(base, "/api/v1/work/projects?page=1&size=200", token=token)["items"])}
    new_projects = []
    for r in conn.execute("SELECT name,summary,status,owner,progress,start_date,due_date,risk FROM projects").fetchall():
        if r["name"] in existing_projects:
            continue
        new_projects.append({
            "name": r["name"] or "", "summary": r["summary"] or "", "status": r["status"] or "进行中",
            "owner": r["owner"] or "", "progress": r["progress"] or 0,
            "startDate": r["start_date"] or None, "dueDate": r["due_date"] or None, "risk": r["risk"] or "",
        })
    if new_projects and not dry:
        for p in new_projects:
            api(base, "/api/v1/work/projects", "POST", p, token)
    stats["projects"] = len(new_projects)

    existing_tasks = {t["title"] for t in (api(base, "/api/v1/work/tasks?page=1&size=300", token=token)["items"])}
    new_tasks = []
    for r in conn.execute("SELECT title,detail,assignee,status,priority,due_date,sort FROM tasks").fetchall():
        if r["title"] in existing_tasks:
            continue
        new_tasks.append({
            "projectId": 0, "title": r["title"] or "", "detail": r["detail"] or "",
            "assignee": r["assignee"] or "", "status": r["status"] or "待办",
            "priority": r["priority"] or "中", "dueDate": r["due_date"] or None, "sort": r["sort"] or 0,
        })
    if new_tasks and not dry:
        for t in new_tasks:
            api(base, "/api/v1/work/tasks", "POST", t, token)
    stats["tasks"] = len(new_tasks)

    existing_members = {m["name"] for m in (api(base, "/api/v1/work/members?page=1&size=200", token=token)["items"])}
    new_members = []
    for r in conn.execute("SELECT name,role,email,status,load,note FROM members").fetchall():
        if r["name"] in existing_members:
            continue
        new_members.append({
            "name": r["name"] or "", "role": r["role"] or "", "email": r["email"] or "",
            "status": r["status"] or "在岗", "load": r["load"] or 0, "note": r["note"] or "",
        })
    if new_members and not dry:
        for m in new_members:
            api(base, "/api/v1/work/members", "POST", m, token)
    stats["members"] = len(new_members)
    return stats


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", default="http://10.0.0.77:8080")
    parser.add_argument("--db", default=os.path.expanduser("~/Library/Application Support/RDWorkbench/workbench.db"))
    parser.add_argument("--user", default="admin")
    parser.add_argument("--password", default="admin123")
    parser.add_argument("--with-work", action="store_true")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    conn = connect(args.db)
    token = None
    if not args.dry_run:
        login = api(args.base, "/api/v1/auth/login", "POST",
                    {"username": args.user, "password": args.password, "clientType": "mac", "deviceName": "migrate"})
        token = login["token"]
        print("登录成功:", login["user"]["username"])

    print("简历:", migrate_resume(conn, args.base, token, args.dry_run))
    print("设置:", migrate_settings(conn, args.base, token, args.dry_run))
    if args.with_work:
        print("工作数据:", migrate_work(conn, args.base, token, args.dry_run))
    conn.close()
    print("完成", "(dry-run)" if args.dry_run else "")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print("失败:", exc, file=sys.stderr)
        sys.exit(1)
