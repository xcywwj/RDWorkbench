package cloud.xcy.workbench.notification;

import cloud.xcy.workbench.common.mybatis.SQLiteOffsetDateTimeTypeHandler;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.mail.watch.MailWatchRuleService;
import cloud.xcy.workbench.mail.service.MailComposeService;
import cloud.xcy.workbench.push.service.PushService;
import cloud.xcy.workbench.work.dto.TaskCreateCmd;
import cloud.xcy.workbench.work.service.TaskService;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

import java.time.OffsetDateTime;
import java.time.LocalDate;
import java.util.List;
import java.util.Map;

@Slf4j
@Service
@RequiredArgsConstructor
public class WorkNotificationService {
    private final JdbcTemplate db;
    private final CurrentUser user;
    private final PushService push;
    private final MailWatchRuleService ruleService;
    private final ProactiveService proactiveService;
    private final TaskService taskService;
    private final MailComposeService mailComposeService;
    private final ObjectMapper objectMapper = new ObjectMapper();

    public record Item(long id, long targetId, String kind, String title, OffsetDateTime createdAt, boolean read) {}
    public record Detail(Item item, String content, String status, OffsetDateTime startAt) {}
    public record MailWatchStatus(String status, OffsetDateTime slot, OffsetDateTime finishedAt,
                                  int checked, int important) {}

    public List<MailWatchStatus> mailWatchStatus() {
        return db.query("""
                SELECT status, slot, finished_at, checked_count, important_count FROM mail_watch_run
                WHERE org_id = ? ORDER BY slot DESC LIMIT 12
                """, (rs, row) -> new MailWatchStatus(rs.getString(1), SQLiteOffsetDateTimeTypeHandler.parse(rs.getString(2)),
                SQLiteOffsetDateTimeTypeHandler.parse(rs.getString(3)), rs.getInt(4), rs.getInt(5)), user.orgId());
    }

    private static final String INBOX_FIELDS = "id, target_id, kind, title, created_at, read_at";
    private static final String OWNED = "org_id = ? AND user_id = ?";

    public List<Item> list() {
        return db.query("SELECT " + INBOX_FIELDS + " FROM work_notifications WHERE " + OWNED +
                " ORDER BY id DESC LIMIT 100", (rs, row) -> new Item(rs.getLong("id"), rs.getLong("target_id"),
                rs.getString("kind"), rs.getString("title"), SQLiteOffsetDateTimeTypeHandler.parse(rs.getString("created_at")),
                rs.getObject("read_at") != null), user.orgId(), user.id());
    }

    public Detail open(long id) {
        long org = user.orgId();
        long viewer = user.id();
        Item item = db.query("SELECT " + INBOX_FIELDS + " FROM work_notifications WHERE id = ? AND " + OWNED,
                (rs, row) -> new Item(rs.getLong("id"), rs.getLong("target_id"), rs.getString("kind"),
                        rs.getString("title"), SQLiteOffsetDateTimeTypeHandler.parse(rs.getString("created_at")), true),
                id, org, viewer).stream().findFirst().orElseThrow(() -> BizException.notFound("通知"));
        String query = switch (item.kind()) {
            case "task_due" -> """
                    SELECT title, detail AS content, status,
                           datetime(due_date, '-8 hours') AS starts
                    FROM tasks WHERE id = ? AND org_id = ? AND NOT deleted
                    """;
            case "meeting_soon" -> """
                    SELECT title, note AS content, '' AS status, start_at AS starts
                    FROM events WHERE id = ? AND org_id = ?
                    """;
            case "mail_message" -> """
                    SELECT m.subject AS title,
                           m.body || COALESCE(CASE WHEN COALESCE(r.reason, '') <> ''
                               THEN char(10)||char(10)||'判断依据：' || r.reason ELSE '' END, '') AS content,
                           m.from_addr AS status, m.mail_date AS starts
                    FROM mails m LEFT JOIN mail_watch_result r ON r.mail_id = m.id
                    WHERE m.id = ? AND m.org_id = ? AND m.folder = '收件箱'
                    """;
            case "mail_important" -> """
                    SELECT 'AI 管家邮件值守' AS title, summary AS content, '' AS status, slot AS starts
                    FROM mail_watch_run WHERE id = ? AND org_id = ? AND status = 'ok'
                    """;
            case "brief_morning", "brief_evening" -> """
                    SELECT title, content, '' AS status, created_at AS starts
                    FROM reports WHERE id = ? AND org_id = ? AND kind IN ('晨报', '工作总结')
                    """;
            case "confirmation" -> """
                    SELECT tool_name AS title, CASE WHEN status = 'pending' THEN arguments ELSE result END AS content,
                           status, NULL AS starts
                    FROM agent_confirmations WHERE id = ? AND org_id = ? AND user_id = ?
                    """;
            case "proposal" -> """
                    SELECT title, why_now || char(10)||char(10)||'建议下一步：' || next_action AS content, status, created_at AS starts
                    FROM proactive_proposal WHERE id = ? AND org_id = ? AND user_id = ?
                    """;
            default -> throw BizException.notFound("通知事项");
        };
        Object[] args = ("confirmation".equals(item.kind()) || "proposal".equals(item.kind()))
                ? new Object[] {item.targetId(), org, viewer} : new Object[] {item.targetId(), org};
        Detail detail = db.query(query, (rs, row) -> new Detail(
                new Item(item.id(), item.targetId(), item.kind(), rs.getString("title"), item.createdAt(), true),
                rs.getString("content"), rs.getString("status"), SQLiteOffsetDateTimeTypeHandler.parse(rs.getString("starts"))), args)
                .stream().findFirst().orElseThrow(() -> BizException.notFound("通知事项"));
        db.update("UPDATE work_notifications SET read_at = datetime('now') WHERE id = ? AND " + OWNED +
                " AND read_at IS NULL", id, org, viewer);
        return detail;
    }

    public record MailDelivery(boolean important, Long notificationId, boolean acceptedByHuawei) {}

    public void requireMailWatchOwner() {
        Boolean allowed = db.queryForObject("""
                SELECT EXISTS (SELECT 1 FROM sys_user_org m JOIN orgs o ON o.id = m.org_id
                  WHERE m.org_id = ? AND m.user_id = ? AND m.role = 'OWNER'
                    AND o.enabled AND o.kind = 'personal')
                """, Boolean.class, user.orgId(), user.id());
        if (!Boolean.TRUE.equals(allowed)) { throw BizException.notFound("个人邮箱值守"); }
    }

    public MailDelivery deliverReviewedMail(long mailId) {
        long org = user.orgId();
        long viewer = user.id();
        List<Long> ids = db.queryForList("""
                UPDATE work_notifications SET next_try_at = datetime('now', '+5 minutes'), attempts = attempts + 1
                WHERE org_id = ? AND user_id = ? AND target_id = ? AND kind = 'mail_message'
                  AND push_at IS NULL AND attempts = 0 RETURNING id
                """, Long.class, org, viewer, mailId);
        if (ids.isEmpty()) { return new MailDelivery(false, null, false); }
        long id = ids.get(0);
        boolean accepted = push.sendWork(viewer, org, id, "AI 管家发现重要邮件");
        if (accepted) { db.update("UPDATE work_notifications SET push_at = datetime('now') WHERE id = ?", id); }
        return new MailDelivery(true, id, accepted);
    }

    public void mailFeedback(long id, boolean important) {
        int written = db.update("""
                INSERT INTO mail_watch_feedback (org_id, sender, subject, important)
                SELECT n.org_id, lower(btrim(m.from_addr)), lower(btrim(m.subject)), ?
                FROM work_notifications n JOIN mails m ON m.id = n.target_id AND m.org_id = n.org_id
                WHERE n.id = ? AND n.org_id = ? AND n.user_id = ? AND n.kind = 'mail_message'
                  AND btrim(m.from_addr) <> '' AND btrim(m.subject) <> ''
                ON CONFLICT (org_id, sender, subject) DO UPDATE
                SET important = excluded.important, updated_at = datetime('now')
                """, important, id, user.orgId(), user.id());
        if (written == 0) { throw BizException.notFound("邮件通知"); }
        Long mailId = db.query("SELECT target_id FROM work_notifications WHERE id = ? AND org_id = ? AND user_id = ?",
                (rs, n) -> rs.getLong(1), id, user.orgId(), user.id()).stream().findFirst().orElse(null);
        if (mailId != null) {
            try {
                ruleService.createFromFeedback(user.orgId(), mailId, important);
            } catch (Exception ex) {
                log.warn("mail feedback rule failed: {}", ex.getMessage());
            }
        }
    }

    public List<MailWatchRuleService.Rule> mailWatchRules() {
        return ruleService.list(user.orgId());
    }

    public void updateMailRule(long id, String ruleText, Boolean important, Boolean enabled) {
        ruleService.update(user.orgId(), id, ruleText, null, null, important, enabled);
    }

    public void deleteMailRule(long id) {
        ruleService.delete(user.orgId(), id);
    }

    public void decideProposal(long notificationId, boolean accept) {
        List<Long> ids = db.query("SELECT target_id FROM work_notifications WHERE id = ? AND org_id = ? AND user_id = ? AND kind = 'proposal'",
                (rs, n) -> rs.getLong(1), notificationId, user.orgId(), user.id());
        if (ids.isEmpty()) {
            throw BizException.notFound("通知");
        }
        decideProposalById(ids.get(0), accept);
    }

    /** 不依赖通知行：AI 提议统一收件箱直接按 proactive_proposal.id 决策（与通知中心共用同一套逻辑）。 */
    public void decideProposalById(long proposalId, boolean accept) {
        List<Map<String, Object>> rows = db.queryForList(
                "SELECT kind, status, payload, title FROM proactive_proposal WHERE id = ? AND org_id = ? AND user_id = ?",
                proposalId, user.orgId(), user.id());
        if (rows.isEmpty()) {
            throw BizException.notFound("建议");
        }
        Map<String, Object> proposal = rows.get(0);
        String proposalKind = String.valueOf(proposal.get("kind"));
        if (!"open".equals(String.valueOf(proposal.get("status")))) {
            return; // 已采纳/已忽略：重复点击不重复执行
        }
        if (!accept) {
            proactiveService.decide(user.orgId(), user.id(), proposalId, false);
            rememberFeedback(proposalId, proposalKind, proposal, false);
            return;
        }
        if ("meeting_task".equals(String.valueOf(proposal.get("kind")))) {
            try {
                JsonNode payload = objectMapper.readTree(String.valueOf(proposal.get("payload")));
                String title = payload.path("title").asText("").trim();
                if (title.isBlank()) {
                    throw new BizException(ErrorCode.BAD_REQUEST, "建议里缺少任务标题");
                }
                long projectId = payload.path("projectId").asLong(0);
                String assignee = payload.path("assignee").asText("");
                String due = payload.path("dueDate").asText("");
                LocalDate dueDate = due.matches("\\d{4}-\\d{2}-\\d{2}") ? LocalDate.parse(due) : null;
                String priority = payload.path("priority").asText("中");
                String detail = payload.path("detail").asText("");
                String source = "会议「" + payload.path("meetingTitle").asText("") + "」纪要";
                String body = (detail.isBlank() ? "" : detail + "\n\n") + "来源：" + source;
                taskService.create(new TaskCreateCmd(title, projectId, body, assignee, null, priority, dueDate, 0));
            } catch (Exception ex) {
                log.warn("meeting proposal {} accept failed: {}", proposalId, ex.getMessage());
                throw new BizException(ErrorCode.INVALID_STATE,
                        ex instanceof BizException be && be.getMessage() != null
                                ? be.getMessage() : "创建任务失败，请稍后重试");
            }
        } else if ("mail_reply".equals(String.valueOf(proposal.get("kind")))) {
            try {
                JsonNode payload = objectMapper.readTree(String.valueOf(proposal.get("payload")));
                long mailId = payload.path("mailId").asLong(0);
                Long accountId = db.query("SELECT account_id FROM mails WHERE id = ? AND org_id = ?",
                                (rs, n) -> rs.getLong(1), mailId, user.orgId())
                        .stream().findFirst().orElse(null);
                mailComposeService.saveDraft(null, new MailComposeService.DraftCmd(
                        accountId,
                        payload.path("to").asText(""),
                        payload.path("subject").asText(""),
                        payload.path("body").asText(""),
                        "正式",
                        "草稿"));
            } catch (Exception ex) {
                log.warn("mail reply proposal {} accept failed: {}", proposalId, ex.getMessage());
                throw new BizException(ErrorCode.INVALID_STATE, "保存回复草稿失败，请稍后重试");
            }
        }
        proactiveService.decide(user.orgId(), user.id(), proposalId, true);
        rememberFeedback(proposalId, proposalKind, proposal, true);
    }

    /** 采纳/忽略 → 记一条 feedback 记忆，供后续语义召回参考用户的偏好。 */
    private void rememberFeedback(long proposalId, String kind, Map<String, Object> proposal, boolean accept) {
        try {
            String title = String.valueOf(proposal.get("title"));
            String content;
            if ("meeting_task".equals(kind)) {
                content = accept ? "用户采纳了管家从会议纪要里提出的待办建议：" + title
                        : "用户忽略了管家从会议纪要里提出的待办建议：" + title;
            } else if ("mail_reply".equals(kind)) {
                content = accept ? "用户采纳了邮件回复建议并把回复存进草稿箱：" + title
                        : "用户忽略了邮件回复建议：" + title;
            } else {
                content = (accept ? "用户采纳了管家建议：" : "用户忽略了管家建议：") + title;
            }
            if (content.length() > 200) {
                content = content.substring(0, 200);
            }
            db.update("""
                    INSERT INTO memories (org_id, kind, content, source, source_type, source_id, confidence,
                                          use_count, created_at, updated_at)
                    VALUES (?, 'fact', ?, 'feedback', 'feedback', ?, 0.6, 0, datetime('now'), datetime('now'))
                    """, user.orgId(), content, proposalId);
        } catch (Exception ex) {
            log.warn("feedback memory failed: {}", ex.getMessage());
        }
    }

    @Scheduled(fixedDelay = 30_000L)
    public void generate() {
        db.update("""
                WITH today AS (SELECT date('now', '+8 hours') AS d),
                recipients AS (
                    SELECT m.org_id, m.user_id, m.role, u.username, u.nickname
                    FROM sys_user_org m JOIN sys_user u ON u.id = m.user_id AND u.status = 1
                    JOIN orgs o ON o.id = m.org_id AND o.enabled
                ),
                reminders AS (
                    SELECT t.org_id, r.user_id, 'task_due' AS kind, t.id AS target_id,
                           t.due_date AS occurrence, t.title,
                           datetime(t.due_date, '+1 day', '-8 hours') AS expires_at
                    FROM tasks t CROSS JOIN today
                    JOIN recipients r ON r.org_id = t.org_id
                    WHERE NOT t.deleted AND t.due_date = today.d AND t.status IN ('待办', '进行中', '待评审')
                      AND (
                        (t.assignee <> '' AND (t.assignee = r.username OR t.assignee = r.nickname))
                        OR (r.role = 'OWNER' AND NOT EXISTS (
                            SELECT 1 FROM recipients a WHERE a.org_id = t.org_id
                              AND t.assignee <> '' AND (t.assignee = a.username OR t.assignee = a.nickname)
                        ))
                      )
                    UNION ALL
                    SELECT e.org_id, r.user_id, 'meeting_soon', e.id,
                           strftime('%s', e.start_at), e.title, e.start_at
                    FROM events e JOIN recipients r ON r.org_id = e.org_id AND r.role = 'OWNER'
                    WHERE e.type = '会议' AND e.start_at > datetime('now') AND e.start_at <= datetime('now', '+30 minutes')
                    UNION ALL
                    SELECT a.org_id, a.user_id, 'confirmation', a.id,
                           CAST(a.id AS TEXT), '管家有一项操作待确认', datetime(a.created_at, '+1 day')
                    FROM agent_confirmations a JOIN recipients r ON r.org_id = a.org_id AND r.user_id = a.user_id
                    WHERE a.status = 'pending' AND a.created_at > datetime('now', '-1 day')
                )
                INSERT INTO work_notifications (org_id, user_id, kind, target_id, occurrence, title, expires_at)
                SELECT org_id, user_id, kind, target_id, occurrence, title, expires_at FROM reminders
                WHERE 1
                ON CONFLICT (org_id, user_id, kind, target_id, occurrence) DO NOTHING
                """);
    }

    @Scheduled(fixedDelay = 15_000L)
    public void deliver() {
        if (!push.workDeliveryAllowed()) { return; }
        // Each claimed row has a lease. The inbox remains available even when the device is offline.
        record Delivery(long id, long org, long recipient, String kind) {}
        List<Delivery> batch = db.query("""
                WITH batch AS (
                    SELECT n.id FROM work_notifications n
                    JOIN sys_user_org m ON m.org_id = n.org_id AND m.user_id = n.user_id
                    JOIN sys_user u ON u.id = n.user_id AND u.status = 1
                    JOIN orgs o ON o.id = n.org_id AND o.enabled
                    WHERE n.push_at IS NULL AND n.read_at IS NULL AND n.expires_at > datetime('now') AND n.next_try_at <= datetime('now')
                      AND EXISTS (SELECT 1 FROM push_tokens p WHERE p.org_id = n.org_id AND p.user_id = n.user_id AND p.enabled = 1)
                      AND ((n.kind = 'task_due' AND EXISTS (
                             SELECT 1 FROM tasks t WHERE t.id = n.target_id AND t.org_id = n.org_id
                               AND t.due_date = n.occurrence AND NOT t.deleted
                               AND t.status IN ('待办', '进行中', '待评审')))
                        OR (n.kind = 'meeting_soon' AND EXISTS (
                             SELECT 1 FROM events e WHERE e.id = n.target_id AND e.org_id = n.org_id
                               AND strftime('%s', e.start_at) = n.occurrence AND e.type = '会议'))
                        OR (n.kind = 'confirmation' AND EXISTS (
                             SELECT 1 FROM agent_confirmations a WHERE a.id = n.target_id
                               AND a.org_id = n.org_id AND a.user_id = n.user_id AND a.status = 'pending'))
                        OR (n.kind = 'mail_message' AND EXISTS (
                             SELECT 1 FROM mails m WHERE m.id = n.target_id AND m.org_id = n.org_id AND m.is_read = 0))
                        OR (n.kind = 'mail_important' AND EXISTS (
                             SELECT 1 FROM mail_watch_result r JOIN mails m ON m.id = r.mail_id
                             WHERE r.run_id = n.target_id AND m.org_id = n.org_id AND m.is_read = 0))
                        OR (n.kind IN ('brief_morning', 'brief_evening') AND EXISTS (
                             SELECT 1 FROM reports r WHERE r.id = n.target_id AND r.org_id = n.org_id))
                        OR (n.kind = 'proposal' AND EXISTS (
                             SELECT 1 FROM proactive_proposal p WHERE p.id = n.target_id
                               AND p.org_id = n.org_id AND p.user_id = n.user_id AND p.status = 'open')))
                    ORDER BY n.next_try_at, n.id LIMIT 8
                )
                UPDATE work_notifications
                SET next_try_at = datetime('now', '+5 minutes'), attempts = attempts + 1
                FROM batch WHERE work_notifications.id = batch.id
                RETURNING id, org_id, user_id, kind
                """, (rs, row) -> new Delivery(rs.getLong(1), rs.getLong(2), rs.getLong(3), rs.getString(4)));
        for (Delivery delivery : batch) {
            String title = switch (delivery.kind()) {
                case "task_due" -> "任务今天到期";
                case "meeting_soon" -> "会议即将开始";
                case "mail_important", "mail_message" -> "AI 管家发现重要邮件";
                case "brief_morning" -> "你的晨报已就绪";
                case "brief_evening" -> "你的收工总结已就绪";
                case "proposal" -> "管家有话对你说";
                default -> "管家待确认";
            };
            if (push.sendWork(delivery.recipient(), delivery.org(), delivery.id(), title)) {
                db.update("UPDATE work_notifications SET push_at = datetime('now') WHERE id = ?", delivery.id());
            }
        }
    }
}
