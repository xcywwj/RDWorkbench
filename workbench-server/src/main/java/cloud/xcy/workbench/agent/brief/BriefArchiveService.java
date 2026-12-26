package cloud.xcy.workbench.agent.brief;

import cloud.xcy.workbench.agent.domain.ChatMessage;
import cloud.xcy.workbench.agent.domain.ChatSession;
import cloud.xcy.workbench.agent.mapper.ChatMessageMapper;
import cloud.xcy.workbench.agent.mapper.ChatSessionMapper;
import cloud.xcy.workbench.auth.domain.SysUser;
import cloud.xcy.workbench.auth.mapper.SysUserMapper;
import cloud.xcy.workbench.work.domain.Report;
import cloud.xcy.workbench.work.mapper.ReportMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.OffsetDateTime;
import java.util.List;

/**
 * 把「晨报 / 每日工作总结」归档进两个固定会话，而不是每天新建会话。
 *
 * 数据来源是客户端已经写进 reports 的报告，因此无论报告是 Mac 端还是手机端生成，
 * 服务端都会在几分钟内把它追加到同一个会话里。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class BriefArchiveService {

    public static final String KIND_MORNING = "晨报";
    public static final String KIND_EVENING = "工作总结";
    public static final String SESSION_MORNING = "晨报";
    public static final String SESSION_EVENING = "每日工作总结";

    private final ReportMapper reportMapper;
    private final ChatSessionMapper sessionMapper;
    private final ChatMessageMapper messageMapper;
    private final BriefArchiveMapper archiveMapper;
    private final SysUserMapper userMapper;

    /** 需要归档的报告：晨报 + 工作总结（日报/周报不在其中）。 */
    public List<Report> pendingReports() {
        return reportMapper.selectList(Wrappers.<Report>lambdaQuery()
                .in(Report::getKind, KIND_MORNING, KIND_EVENING)
                .orderByAsc(Report::getReportDate)
                .orderByAsc(Report::getId)
                .last("limit 200"));
    }

    /**
     * 归档一份报告：找到（或创建）所属组织的固定会话，追加一条消息。
     * 事务内最后写 brief_archive 占位，唯一约束保证并发下不会重复。
     *
     * @return true 表示本次新归档，false 表示已归档过
     */
    @Transactional
    public boolean archive(Report report) {
        Long orgId = report.getOrgId();
        Long userId = ownerOf(orgId);
        if (userId == null) {
            log.warn("skip brief archive: org {} has no user", orgId);
            return false;
        }
        String sessionTitle = KIND_EVENING.equals(report.getKind()) ? SESSION_EVENING : SESSION_MORNING;

        ChatSession session = sessionMapper.selectOne(Wrappers.<ChatSession>lambdaQuery()
                .eq(ChatSession::getOrgId, orgId)
                .eq(ChatSession::getUserId, userId)
                .eq(ChatSession::getTitle, sessionTitle)
                .orderByAsc(ChatSession::getId)
                .last("limit 1"));
        if (session == null) {
            session = new ChatSession();
            session.setOrgId(orgId);
            session.setUserId(userId);
            session.setTitle(sessionTitle);
            // 归档会话：只追加报告，不做对话压缩
            session.setKind("archive");
            sessionMapper.insert(session);
        }

        ChatMessage message = new ChatMessage();
        message.setSessionId(session.getId());
        message.setOrgId(orgId);
        message.setRole("assistant");
        message.setContent(render(report));
        message.setTokens(0);
        message.setCreatedAt(OffsetDateTime.now());
        messageMapper.insert(message);

        int rows = archiveMapper.insertIgnore(report.getId(), orgId, session.getId(),
                message.getId(), OffsetDateTime.now());
        if (rows == 0) {
            // 另一轮已经归档过：抛异常回滚刚插入的消息，避免重复
            throw new AlreadyArchived();
        }

        session.setUpdatedAt(OffsetDateTime.now());
        sessionMapper.updateById(session);
        return true;
    }

    private String render(Report report) {
        String date = report.getReportDate() == null ? "" : report.getReportDate().toString();
        String title = report.getTitle() == null || report.getTitle().isBlank()
                ? KIND_MORNING.equals(report.getKind()) ? "晨报" : "每日工作总结"
                : report.getTitle();
        String body = report.getContent() == null ? "" : report.getContent();
        // 标题里通常已经带了日期（如「晨报·2026-12-11」），不要再重复一次
        String suffix = date.isEmpty() || title.contains(date) ? "" : "（" + date + "）";
        return "## " + title + suffix + "\n\n" + body;
    }

    private Long ownerOf(Long orgId) {
        SysUser user = userMapper.selectOne(Wrappers.<SysUser>lambdaQuery()
                .eq(SysUser::getOrgId, orgId)
                .orderByAsc(SysUser::getId)
                .last("limit 1"));
        return user == null ? null : user.getId();
    }

    /** 并发归档冲突，用异常触发事务回滚。 */
    public static class AlreadyArchived extends RuntimeException {
        public AlreadyArchived() {
            super("already archived");
        }
    }
}
