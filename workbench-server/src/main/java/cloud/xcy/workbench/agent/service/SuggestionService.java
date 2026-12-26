package cloud.xcy.workbench.agent.service;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.time.OffsetDateTime;

/**
 * 对话里的「秘书建议」卡片：模型可主动调用 suggest_next 提出一条建议，
 * 用户可采纳或忽略；忽略也写进长期记忆，下次判断会参考。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SuggestionService {

    private final JdbcTemplate db;

    public record Suggestion(long id, String text, String action, String status, OffsetDateTime createdAt) {
    }

    public long create(long orgId, long userId, Long sessionId, String text, String action) {
        if (text == null || text.isBlank()) {
            return 0;
        }
        String t = text.length() > 1000 ? text.substring(0, 1000) : text;
        String a = action == null ? "" : (action.length() > 500 ? action.substring(0, 500) : action);
        Long id = db.queryForObject("""
                INSERT INTO agent_suggestions (org_id, user_id, session_id, text, action)
                VALUES (?, ?, ?, ?, ?) RETURNING id
                """, Long.class, orgId, userId, sessionId, t, a);
        return id == null ? 0 : id;
    }

    /** 采纳或忽略。忽略时把这次判断写进长期记忆。 */
    public boolean decide(long orgId, long userId, long id, boolean accept) {
        int updated = db.update("""
                UPDATE agent_suggestions SET status = ?, decided_at = datetime('now')
                WHERE id = ? AND org_id = ? AND user_id = ? AND status = 'open'
                """, accept ? "accepted" : "dismissed", id, orgId, userId);
        if (updated == 0) {
            return false;
        }
        if (!accept) {
            String text = db.query("SELECT text FROM agent_suggestions WHERE id = ? AND org_id = ?",
                    (rs, n) -> rs.getString(1), id, orgId).stream().findFirst().orElse("");
            if (!text.isBlank()) {
                String content = "用户忽略过这条建议：「" + (text.length() > 200 ? text.substring(0, 200) : text) + "」";
                db.update("INSERT INTO memories (org_id, kind, content, source) VALUES (?, 'preference', ?, 'suggestion')",
                        orgId, content);
            }
        }
        return true;
    }
}
