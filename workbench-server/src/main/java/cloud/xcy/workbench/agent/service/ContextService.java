package cloud.xcy.workbench.agent.service;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.util.List;

/**
 * 管家上下文：用户「此刻正在看的对象」+ 最近动态。
 * 两类信息都在拼 system prompt 时注入，让管家知道「你在忙什么」「你指的是哪一封」。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class ContextService {

    private static final ZoneId ZONE = ZoneId.of("Asia/Shanghai");
    private static final DateTimeFormatter TS = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm");

    private final JdbcTemplate db;

    /** 对象上下文：mail / task / project。查不到或类型未知返回空串。 */
    public String describeContext(long orgId, String type, Long id) {
        if (type == null || type.isBlank() || id == null || id <= 0) {
            return "";
        }
        try {
            return switch (type) {
                case "mail" -> mailContext(orgId, id);
                case "task" -> taskContext(orgId, id);
                case "project" -> projectContext(orgId, id);
                default -> "";
            };
        } catch (Exception ex) {
            log.warn("context lookup failed type={} id={}: {}", type, id, ex.getMessage());
            return "";
        }
    }

    private String mailContext(long orgId, long id) {
        var rows = db.query("""
                SELECT subject, from_addr, mail_date, left(body, 1200)
                FROM mails WHERE id = ? AND org_id = ? AND folder = '收件箱'
                """, (rs, n) -> {
            String body = rs.getString(4) == null ? "" : rs.getString(4).trim();
            return "用户当前选中的邮件（邮件 ID " + id + "）：\n"
                    + "主题：" + rs.getString(1) + "\n"
                    + "发件人：" + rs.getString(2) + "\n"
                    + "时间：" + (rs.getObject(3) == null ? "" : rs.getObject(3).toString()) + "\n"
                    + "正文摘录：" + (body.length() > 800 ? body.substring(0, 800) : body);
        }, id, orgId);
        return rows.isEmpty() ? "" : rows.get(0);
    }

    private String taskContext(long orgId, long id) {
        var rows = db.query("""
                SELECT title, detail, status, priority, assignee, due_date
                FROM tasks WHERE id = ? AND org_id = ? AND NOT deleted
                """, (rs, n) -> "用户当前选中的任务（任务 ID " + id + "）：\n"
                + "标题：" + rs.getString(1) + "\n"
                + "详情：" + trim(rs.getString(2), 600) + "\n"
                + "状态：" + rs.getString(3) + "；优先级：" + rs.getString(4)
                + "；执行人：" + rs.getString(5) + "；截止：" + (rs.getObject(6) == null ? "" : rs.getObject(6).toString()),
                id, orgId);
        return rows.isEmpty() ? "" : rows.get(0);
    }

    private String projectContext(long orgId, long id) {
        var rows = db.query("""
                SELECT name, summary, status, progress, due_date
                FROM projects WHERE id = ? AND org_id = ? AND NOT deleted
                """, (rs, n) -> "用户当前选中的项目（项目 ID " + id + "）：\n"
                + "名称：" + rs.getString(1) + "；状态：" + rs.getString(3)
                + "；进度：" + rs.getInt(4) + "%"
                + (rs.getObject(5) == null ? "" : "；截止：" + rs.getObject(5).toString()) + "\n"
                + "简介：" + trim(rs.getString(2), 400),
                id, orgId);
        return rows.isEmpty() ? "" : rows.get(0);
    }

    /** 最近动态：任务/会议/未读邮件/待确认，控制在十几行内，避免每轮撑大 prompt。 */
    public String recentDynamics(long orgId) {
        try {
            StringBuilder sb = new StringBuilder();
            sb.append("当前时间：").append(ZonedDateTime.now(ZONE).format(TS)).append("（Asia/Shanghai）\n");
            sb.append("最近动态（系统自动汇总，供参考，不要逐条复述）：\n");

            int doing = count("SELECT count(*) FROM tasks WHERE org_id = ? AND NOT deleted AND status = '进行中'", orgId);
            int dueToday = count("""
                    SELECT count(*) FROM tasks WHERE org_id = ? AND NOT deleted
                      AND status IN ('待办', '进行中', '待评审')
                      AND due_date = date('now', '+8 hours')
                    """, orgId);
            int overdue = count("""
                    SELECT count(*) FROM tasks WHERE org_id = ? AND NOT deleted
                      AND status IN ('待办', '进行中', '待评审')
                      AND due_date < date('now', '+8 hours')
                    """, orgId);
            sb.append("- 任务：进行中 ").append(doing).append(" 条，今日到期 ").append(dueToday)
                    .append(" 条，已逾期 ").append(overdue).append(" 条");

            List<String> dueTitles = db.query("""
                    SELECT title || '（' || substr(due_date, 6, 5) || '）' FROM tasks
                    WHERE org_id = ? AND NOT deleted AND status IN ('待办', '进行中', '待评审')
                      AND due_date <= date('now', '+8 hours')
                    ORDER BY due_date LIMIT 3
                    """, (rs, n) -> rs.getString(1), orgId);
            if (!dueTitles.isEmpty()) {
                sb.append("；最近到期：").append(String.join("；", dueTitles));
            }
            sb.append('\n');

            List<String> meetings = db.query("""
                    SELECT '「' || title || '」' || strftime('%m-%d %H:%M', start_at, '+8 hours')
                    FROM events WHERE org_id = ? AND type = '会议'
                      AND start_at > datetime('now') AND start_at <= datetime('now', '+24 hours')
                    ORDER BY start_at LIMIT 3
                    """, (rs, n) -> rs.getString(1), orgId);
            if (!meetings.isEmpty()) {
                sb.append("- 未来 24 小时会议：").append(String.join("；", meetings)).append('\n');
            }

            int unread = count("SELECT count(*) FROM mails WHERE org_id = ? AND folder = '收件箱' AND is_read = 0", orgId);
            sb.append("- 未读邮件 ").append(unread).append(" 封");
            int pending = count("""
                    SELECT count(*) FROM agent_confirmations
                    WHERE org_id = ? AND status = 'pending' AND created_at > datetime('now', '-1 day')
                    """, orgId);
            if (pending > 0) {
                sb.append("；待你确认的管家操作 ").append(pending).append(" 项");
            }
            return sb.toString();
        } catch (Exception ex) {
            log.warn("recent dynamics failed org={}: {}", orgId, ex.getMessage());
            return "";
        }
    }

    private int count(String sql, long orgId) {
        Integer n = db.queryForObject(sql, Integer.class, orgId);
        return n == null ? 0 : n;
    }

    private static String trim(String text, int max) {
        if (text == null) {
            return "";
        }
        return text.length() > max ? text.substring(0, max) + "…" : text;
    }
}
