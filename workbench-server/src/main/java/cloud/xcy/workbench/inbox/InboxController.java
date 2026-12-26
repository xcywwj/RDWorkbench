package cloud.xcy.workbench.inbox;

import cloud.xcy.workbench.common.mybatis.SQLiteOffsetDateTimeTypeHandler;

import cloud.xcy.workbench.agent.service.SuggestionService;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.notification.WorkNotificationService;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;

/**
 * AI 提议统一收件箱：把「管家主动提议」(proactive_proposal: 会议→任务、重要邮件→回复)
 * 与「对话里 suggest_next 的建议」(agent_suggestions) 收进同一个列表，统一采纳/忽略。
 */
@RestController
@RequiredArgsConstructor
@RequestMapping("/api/v1/inbox")
public class InboxController {

    private final JdbcTemplate db;
    private final CurrentUser user;
    private final SuggestionService suggestionService;
    private final WorkNotificationService notifications;

    public record InboxItem(String uid, String source, long sourceId, String kind, String title,
                            String detail, String nextAction, String status, OffsetDateTime createdAt,
                            Long notificationId) {
    }

    @GetMapping
    public Result<List<InboxItem>> list() {
        long org = user.orgId();
        long uid = user.id();
        List<InboxItem> items = new ArrayList<>();

        db.query("""
                SELECT p.id, p.kind, p.title, p.why_now, p.next_action, p.status, p.created_at,
                       (SELECT min(n.id) FROM work_notifications n
                         WHERE n.org_id = p.org_id AND n.user_id = p.user_id AND n.kind = 'proposal'
                           AND n.target_id = p.id) AS notification_id
                  FROM proactive_proposal p
                 WHERE p.org_id = ? AND p.user_id = ?
                 ORDER BY p.created_at DESC, p.id DESC LIMIT 100
                """, (rs, n) -> new InboxItem(
                "proposal-" + rs.getLong("id"), "proposal", rs.getLong("id"), rs.getString("kind"),
                rs.getString("title"), rs.getString("why_now"), rs.getString("next_action"),
                rs.getString("status"), SQLiteOffsetDateTimeTypeHandler.parse(rs.getString("created_at")),
                (Long) rs.getObject("notification_id")), org, uid).forEach(items::add);

        db.query("""
                SELECT id, text, action, status, created_at FROM agent_suggestions
                 WHERE org_id = ? AND user_id = ?
                 ORDER BY created_at DESC, id DESC LIMIT 100
                """, (rs, n) -> new InboxItem(
                "suggestion-" + rs.getLong("id"), "suggestion", rs.getLong("id"), "suggestion",
                rs.getString("text"), null, rs.getString("action"), rs.getString("status"),
                SQLiteOffsetDateTimeTypeHandler.parse(rs.getString("created_at")), null), org, uid).forEach(items::add);

        items.sort(Comparator.comparing(InboxItem::createdAt,
                Comparator.nullsLast(Comparator.reverseOrder())));
        return Result.ok(items);
    }

    public record Decide(@jakarta.validation.constraints.NotNull Boolean accept) {
    }

    @PostMapping("/proposal/{id}/decide")
    public Result<Void> decideProposal(@PathVariable long id, @RequestBody Decide body) {
        notifications.decideProposalById(id, Boolean.TRUE.equals(body.accept()));
        return Result.ok();
    }

    @PostMapping("/suggestion/{id}/decide")
    public Result<Void> decideSuggestion(@PathVariable long id, @RequestBody Decide body) {
        suggestionService.decide(user.orgId(), user.id(), id, Boolean.TRUE.equals(body.accept()));
        return Result.ok();
    }
}
