// Store 的员工沟通域读写：1on1 谈话记录（TalkItem）。
//
// 只有存 / 删两条路径，读在 Store.reload() 里统一做；points 列的 JSON 由 TalkPoint 编解码，
// 这里原样存取字符串，不解析也不校验。
//
import Foundation

extension Store {

    // talks（员工沟通谈话）
    @discardableResult
    func saveTalk(_ t: TalkItem) -> Int64 {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.saveTalk(t))
            return t.id
        }
        var id = t.id
        if t.id == 0 {
            id = db.run("INSERT INTO talks(member_id,talk_date,place,category,mood,participants,summary,advice,goal,plan,points,result,status,created_at,org_id) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                        [t.memberId, t.talkDate, t.place, t.category, t.mood, t.participants, t.summary, t.advice,
                         t.goal, t.plan, t.points, t.result, t.status, DateUtil.now(), currentOrgId])
        } else {
            db.run("UPDATE talks SET member_id=?,talk_date=?,place=?,category=?,mood=?,participants=?,summary=?,advice=?,goal=?,plan=?,points=?,result=?,status=? WHERE id=?",
                   [t.memberId, t.talkDate, t.place, t.category, t.mood, t.participants, t.summary, t.advice,
                    t.goal, t.plan, t.points, t.result, t.status, t.id])
        }
        reload()
        return id
    }

    func deleteTalk(_ id: Int64) {
        if RemoteBridge.shared.isOnline, let writer = RemoteBridge.shared.writer {
            writer(.deleteTalk(id))
            return
        }
        db.run("DELETE FROM talks WHERE id=?", [id])
        reload()
    }
}
