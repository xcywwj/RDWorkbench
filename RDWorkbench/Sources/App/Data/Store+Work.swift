// Store 的工作协同域读写：项目、任务、成员、汇报、会议、日程，以及项目/日报联动用的 Git 仓库配置。
//
// 全部是 extension Store，方法体沿用拆分前的 SQL 与排序，没有做任何加工；
// reload() 在 Store.swift 里统一刷新这些列表，这里的方法写完直接调它。
// 任务的 sort 是看板列内顺序，moveTask 会重排整列，改它之前先确认和拖拽 UI 的落点约定。
//
import Foundation

extension Store {

    // projects
    func saveProject(_ p: Project) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.saveProject(p))
            if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p }
            else if p.id != 0 { projects.append(p) }
            Task { await RemoteBridge.shared.refresh?() }
            return
        }
        let now = DateUtil.now()
        if p.id == 0 {
            db.run("INSERT INTO projects(name,summary,status,owner,progress,start_date,due_date,risk,repo_ids,created_at,updated_at,org_id) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                   [p.name, p.summary, p.status, p.owner, p.progress, p.startDate, p.dueDate, p.risk, p.repoIds, now, now, currentOrgId])
        } else {
            db.run("UPDATE projects SET name=?,summary=?,status=?,owner=?,progress=?,start_date=?,due_date=?,risk=?,repo_ids=?,updated_at=? WHERE id=?",
                   [p.name, p.summary, p.status, p.owner, p.progress, p.startDate, p.dueDate, p.risk, p.repoIds, now, p.id])
        }
        reload()
    }

    /// 在线模式下等待服务端确认的项目保存（新建/编辑弹窗用）；成功返回 nil，失败返回可读原因。
    func saveProjectAndWait(_ p: Project) async -> String? {
        if RemoteBridge.shared.isOnline {
            guard let save = RemoteBridge.shared.saveProjectAwait else {
                return "尚未连接服务端，请到「设置 → 服务端连接」登录后重试"
            }
            return await save(p)
        }
        saveProject(p)
        return nil
    }

    func deleteProject(_ id: Int64) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.deleteProject(id))
            projects.removeAll { $0.id == id }
            Task { await RemoteBridge.shared.refresh?() }
            return
        }
        db.run("DELETE FROM projects WHERE id=?", [id])
        db.run("DELETE FROM tasks WHERE project_id=?", [id])
        reload()
    }

    /// 在线模式的乐观更新：先改内存里的任务，界面立即响应；随后 refresh 校准
    private func applyTaskLocally(_ t: TaskItem) {
        if let i = tasks.firstIndex(where: { $0.id == t.id }) {
            tasks[i] = t
        } else if t.id != 0 {
            tasks.append(t)
        }
    }

    // tasks
    func saveTaskAndWait(_ task: TaskItem, version: Int64?) async -> String? {
        if RemoteBridge.shared.isOnline {
            guard let save = RemoteBridge.shared.saveTaskAwait else {
                return "尚未连接服务端，请到「设置 → 服务端连接」登录后重试"
            }
            return await save(task, version)
        }
        saveTask(task)
        return nil
    }

    func saveTask(_ t: TaskItem) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.saveTask(t))
            applyTaskLocally(t)
            Task { await RemoteBridge.shared.refresh?() }
            return
        }
        let now = DateUtil.now()
        if t.id == 0 {
            // 新任务排到所属状态列的末尾
            let maxSort = db.query("SELECT COALESCE(MAX(sort), -1) AS m FROM tasks WHERE status=?", [t.status]).first?["m"]
            let next = (Int(maxSort ?? "0") ?? 0) + 1
            db.run("INSERT INTO tasks(project_id,title,detail,assignee,status,priority,due_date,sort,created_at,updated_at,org_id) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                   [t.projectId, t.title, t.detail, t.assignee, t.status, t.priority, t.dueDate, next, now, now, currentOrgId])
        } else {
            db.run("UPDATE tasks SET project_id=?,title=?,detail=?,assignee=?,status=?,priority=?,due_date=?,updated_at=? WHERE id=?",
                   [t.projectId, t.title, t.detail, t.assignee, t.status, t.priority, t.dueDate, now, t.id])
        }
        reload()
    }

    func setTaskStatus(_ id: Int64, _ status: String) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.setTaskStatus(id, status))
            if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].status = status }
            Task { await RemoteBridge.shared.refresh?() }
            return
        }
        db.run("UPDATE tasks SET status=?, updated_at=? WHERE id=?", [status, DateUtil.now(), id])
        reload()
    }

    /// 看板拖拽落点：把任务移到目标状态列的第 index 位（0 = 头部），
    /// 该列其余任务按插入顺序重排 sort，实现"塞到任何两个中间"。
    func moveTask(_ id: Int64, to status: String, index: Int) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.setTaskStatus(id, status))
            if let i = tasks.firstIndex(where: { $0.id == id }) { tasks[i].status = status }
            Task { await RemoteBridge.shared.refresh?() }
            return
        }
        let others = tasks
            .filter { $0.status == status && $0.id != id }
            .sorted { $0.sort < $1.sort }
        let idx = max(0, min(index, others.count))
        var ordered = others.map { $0.id }
        ordered.insert(id, at: idx)
        let now = DateUtil.now()
        for (i, tid) in ordered.enumerated() {
            if tid == id {
                db.run("UPDATE tasks SET status=?, sort=?, updated_at=? WHERE id=?", [status, i, now, tid])
            } else {
                db.run("UPDATE tasks SET sort=? WHERE id=?", [i, tid])
            }
        }
        reload()
    }

    func deleteTask(_ id: Int64) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.deleteTask(id))
            tasks.removeAll { $0.id == id }
            Task { await RemoteBridge.shared.refresh?() }
            return
        }
        db.run("DELETE FROM tasks WHERE id=?", [id])
        reload()
    }

    // members
    func saveMember(_ m: Member) {
        if m.id == 0 {
            db.run("INSERT INTO members(name,role,email,status,load,note,created_at,org_id) VALUES(?,?,?,?,?,?,?,?)",
                   [m.name, m.role, m.email, m.status, m.load, m.note, DateUtil.now(), currentOrgId])
        } else {
            db.run("UPDATE members SET name=?,role=?,email=?,status=?,load=?,note=? WHERE id=?",
                   [m.name, m.role, m.email, m.status, m.load, m.note, m.id])
        }
        reload()
    }

    func deleteMember(_ id: Int64) {
        db.run("DELETE FROM members WHERE id=?", [id])
        reload()
    }

    // reports
    func saveReport(_ r: ReportItem) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.saveReport(r)); return }

        if r.id == 0 {
            db.run("INSERT INTO reports(member_id,kind,title,content,report_date,created_at,org_id) VALUES(?,?,?,?,?,?,?)",
                   [r.memberId, r.kind, r.title, r.content, r.reportDate, DateUtil.now(), currentOrgId])
        } else {
            db.run("UPDATE reports SET member_id=?,kind=?,title=?,content=?,report_date=? WHERE id=?",
                   [r.memberId, r.kind, r.title, r.content, r.reportDate, r.id])
        }
        reload()
    }

    func deleteReport(_ id: Int64) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.deleteReport(id)); return }

        db.run("DELETE FROM reports WHERE id=?", [id])
        reload()
    }

    // meetings
    func saveMeeting(_ m: MeetingItem) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.saveMeeting(m)); return }

        if m.id == 0 {
            db.run("INSERT INTO meetings(title,meet_date,attendees,minutes,created_at,org_id) VALUES(?,?,?,?,?,?)",
                   [m.title, m.meetDate, m.attendees, m.minutes, DateUtil.now(), currentOrgId])
        } else {
            db.run("UPDATE meetings SET title=?,meet_date=?,attendees=?,minutes=? WHERE id=?",
                   [m.title, m.meetDate, m.attendees, m.minutes, m.id])
        }
        reload()
    }

    func deleteMeeting(_ id: Int64) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.deleteMeeting(id)); return }

        db.run("DELETE FROM meetings WHERE id=?", [id])
        reload()
    }

    // events
    func saveEvent(_ e: EventItem) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.saveEvent(e)); return }

        if e.id == 0 {
            db.run("INSERT INTO events(title,start_at,end_at,type,place,note,created_at,org_id) VALUES(?,?,?,?,?,?,?,?)",
                   [e.title, e.startAt, e.endAt, e.type, e.place, e.note, DateUtil.now(), currentOrgId])
        } else {
            db.run("UPDATE events SET title=?,start_at=?,end_at=?,type=?,place=?,note=? WHERE id=?",
                   [e.title, e.startAt, e.endAt, e.type, e.place, e.note, e.id])
        }
        reload()
    }

    func deleteEvent(_ id: Int64) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer { writer(.deleteEvent(id)); return }

        db.run("DELETE FROM events WHERE id=?", [id])
        reload()
    }

    // repos
    func saveRepo(_ r: RepoItem) {
        // 凭据只加密后落库（库里不出现明文 token / 密码）
        let token = SecretVault.seal(r.token), pass = SecretVault.seal(r.password)
        if r.id == 0 {
            db.run("INSERT INTO repos(name,local_path,base_url,owner,repo_name,auth_type,token,username,password,default_branch,enabled,last_sync,last_error,created_at,org_id) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                   [r.name, r.localPath, r.baseUrl, r.owner, r.repoName, r.authType, token, r.username, pass, r.defaultBranch, r.enabled, r.lastSync, r.lastError, DateUtil.now(), currentOrgId])
        } else {
            db.run("UPDATE repos SET name=?,local_path=?,base_url=?,owner=?,repo_name=?,auth_type=?,token=?,username=?,password=?,default_branch=?,enabled=? WHERE id=?",
                   [r.name, r.localPath, r.baseUrl, r.owner, r.repoName, r.authType, token, r.username, pass, r.defaultBranch, r.enabled, r.id])
        }
        reload()
    }

    func deleteRepo(_ id: Int64) {
        db.run("DELETE FROM repos WHERE id=?", [id])
        db.run("DELETE FROM repo_cache WHERE repo_id=?", [id])
        reload()
    }

    func touchRepo(_ id: Int64, error: String?) {
        db.run("UPDATE repos SET last_sync=?, last_error=? WHERE id=?", [DateUtil.now(), error ?? "", id])
        reload()
    }

    func cacheSet(repoId: Int64, kind: String, payload: String) {
        db.run("INSERT INTO repo_cache(repo_id,kind,payload,updated_at) VALUES(?,?,?,?) ON CONFLICT(repo_id,kind) DO UPDATE SET payload=excluded.payload, updated_at=excluded.updated_at",
               [repoId, kind, payload, DateUtil.now()])
    }

    func cacheGet(repoId: Int64, kind: String) -> String? {
        db.query("SELECT payload FROM repo_cache WHERE repo_id=? AND kind=?", [repoId, kind]).first?["payload"]
    }

    func cacheAge(repoId: Int64, kind: String) -> String? {
        db.query("SELECT updated_at FROM repo_cache WHERE repo_id=? AND kind=?", [repoId, kind]).first?["updated_at"]
    }

    func cacheKinds(repoId: Int64) -> [String] {
        db.query("SELECT kind FROM repo_cache WHERE repo_id=? ORDER BY kind", [repoId]).compactMap { $0["kind"] }
    }
}
