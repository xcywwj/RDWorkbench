package cloud.xcy.workbench.notification;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

/**
 * 主动提议引擎：事件 → 判断 → 提议。
 *
 * 扫描「值得现在说」的工作台事件（任务逾期、任务停滞），生成一条
 * proactive_proposal（为什么现在说 + 建议下一步），再以 work_notifications
 * 的 kind=proposal 走现有通知/推送通道（QuietHours、工作时段、仅工作日三道闸门照常生效）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class ProactiveService {

    private final JdbcTemplate db;

    @Scheduled(fixedDelay = 300_000L, initialDelay = 60_000L)
    public void tick() {
        for (long org : db.queryForList("""
                SELECT DISTINCT o.id FROM orgs o JOIN sys_user_org m ON m.org_id = o.id
                JOIN sys_user u ON u.id = m.user_id AND u.status = 1
                WHERE o.enabled AND o.kind = 'personal' AND m.role = 'OWNER'
                """, Long.class)) {
            try {
                scan(org);
            } catch (Exception ex) {
                log.warn("proactive scan failed org={}: {}", org, ex.getMessage());
            }
        }
    }

    private void scan(long org) {
        // ① 任务逾期：截止日已过且还在待办/进行中/待评审
        int overdue = db.update("""
                INSERT INTO proactive_proposal (org_id, user_id, kind, target_id, title, why_now,
                                                next_action, occurrence)
                SELECT m.org_id, m.user_id, 'task_overdue', t.id,
                       '任务已逾期：' || t.title,
                       '截止 ' || substr(t.due_date, 6, 5) || '，已逾期 '
                           || CAST(julianday(date('now', '+8 hours')) - julianday(t.due_date) AS INTEGER)
                           || ' 天，当前状态：' || t.status,
                       '更新任务状态或调整截止日期；需要我帮忙改就直接说。',
                       date('now', '+8 hours')
                FROM tasks t
                JOIN sys_user_org m ON m.org_id = t.org_id AND m.role = 'OWNER'
                JOIN sys_user u ON u.id = m.user_id AND u.status = 1
                WHERE t.org_id = ? AND NOT t.deleted AND t.status IN ('待办', '进行中', '待评审')
                  AND t.due_date < date('now', '+8 hours')
                  AND t.due_date >= date('now', '+8 hours', '-7 days')
                ON CONFLICT (org_id, user_id, kind, target_id, occurrence) DO NOTHING
                """, org);
        if (overdue > 0) {
            log.info("proactive overdue proposals created org={} count={}", org, overdue);
        }

        // ② 任务停滞：进行中且 3 天没有更新（按周去重，一周最多提醒一次）
        int stale = db.update("""
                INSERT INTO proactive_proposal (org_id, user_id, kind, target_id, title, why_now,
                                                next_action, occurrence)
                SELECT m.org_id, m.user_id, 'task_stale', t.id,
                       '任务停滞 3 天：' || t.title,
                       '任务处于「进行中」已 '
                           || CAST(julianday(date('now', '+8 hours'))
                                   - julianday(date(t.updated_at, '+8 hours')) AS INTEGER)
                           || ' 天没有更新',
                       '确认是否还在推进，或改成待办/已完成；也可以直接让我更新。',
                       strftime('%Y-%W', 'now', '+8 hours')
                FROM tasks t
                JOIN sys_user_org m ON m.org_id = t.org_id AND m.role = 'OWNER'
                JOIN sys_user u ON u.id = m.user_id AND u.status = 1
                WHERE t.org_id = ? AND NOT t.deleted AND t.status = '进行中'
                  AND t.updated_at < datetime('now', '-3 days')
                ON CONFLICT (org_id, user_id, kind, target_id, occurrence) DO NOTHING
                """, org);
        if (stale > 0) {
            log.info("proactive stale proposals created org={} count={}", org, stale);
        }

        // 把刚生成的提议投进通知箱
        db.update("""
                INSERT INTO work_notifications (org_id, user_id, kind, target_id, occurrence, title, expires_at)
                SELECT p.org_id, p.user_id, 'proposal', p.id, p.occurrence, p.title,
                       datetime('now', '+2 days')
                FROM proactive_proposal p
                WHERE p.org_id = ? AND p.status = 'open'
                  AND p.created_at > datetime('now', '-10 minutes')
                ON CONFLICT (org_id, user_id, kind, target_id, occurrence) DO NOTHING
                """, org);
    }

    /** 用户采纳/忽略一条提议（也用于「交给管家办」后收尾）。 */
    public void decide(long orgId, long userId, long proposalId, boolean accept) {
        db.update("""
                UPDATE proactive_proposal SET status = ?, decided_at = datetime('now')
                WHERE id = ? AND org_id = ? AND user_id = ? AND status = 'open'
                """, accept ? "accepted" : "dismissed", proposalId, orgId, userId);
    }
}
