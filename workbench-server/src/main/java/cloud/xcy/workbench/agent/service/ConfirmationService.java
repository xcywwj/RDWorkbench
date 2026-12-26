package cloud.xcy.workbench.agent.service;

import cloud.xcy.workbench.agent.domain.AgentConfirmation;
import cloud.xcy.workbench.agent.dto.ConfirmCmd;
import cloud.xcy.workbench.agent.mapper.AgentConfirmationMapper;
import cloud.xcy.workbench.agent.tool.ToolRegistry;
import cloud.xcy.workbench.agent.vo.ConfirmationVO;
import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.kb.dto.MemoryDtos;
import cloud.xcy.workbench.kb.service.MemoryService;
import cloud.xcy.workbench.mail.service.MailMessageService;
import cloud.xcy.workbench.skill.service.SkillService;
import cloud.xcy.workbench.work.dto.TaskCreateCmd;
import cloud.xcy.workbench.work.dto.TaskUpdateCmd;
import cloud.xcy.workbench.work.service.TaskService;
import cloud.xcy.workbench.work.vo.TaskVO;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.OffsetDateTime;
import java.time.LocalDate;
import java.util.List;
import java.util.LinkedHashSet;

@Slf4j
@Service
@RequiredArgsConstructor
public class ConfirmationService {

    private final AgentConfirmationMapper confirmationMapper;
    private final TaskService taskService;
    private final MailMessageService mailMessageService;
    private final SkillService skillService;
    private final MemoryService memoryService;
    private final CurrentUser currentUser;
    private final ObjectMapper objectMapper = new ObjectMapper();

    /** 会话里最新的未决确认（给历史消息用）。 */
    public AgentConfirmation pendingOf(Long sessionId) {
        return confirmationMapper.selectOne(Wrappers.<AgentConfirmation>lambdaQuery()
                .eq(AgentConfirmation::getSessionId, sessionId)
                .eq(AgentConfirmation::getStatus, "pending")
                .orderByDesc(AgentConfirmation::getId)
                .last("limit 1"));
    }

    public AgentConfirmation create(Long orgId, Long userId, Long sessionId, String toolName, String arguments) {
        AgentConfirmation confirmation = new AgentConfirmation();
        confirmation.setOrgId(orgId);
        confirmation.setUserId(userId);
        confirmation.setSessionId(sessionId);
        confirmation.setToolName(toolName);
        confirmation.setArguments(arguments == null ? "{}" : arguments);
        confirmation.setStatus("pending");
        confirmation.setResult("");
        confirmation.setCreatedAt(OffsetDateTime.now());
        confirmationMapper.insert(confirmation);
        return confirmation;
    }

    public List<ConfirmationVO> list(Long sessionId, String status) {
        return confirmationMapper.selectList(Wrappers.<AgentConfirmation>lambdaQuery()
                        .eq(AgentConfirmation::getOrgId, currentUser.orgId())
                        .and(w -> w.eq(AgentConfirmation::getUserId, currentUser.id())
                                .or().isNull(AgentConfirmation::getUserId))
                        .eq(sessionId != null, AgentConfirmation::getSessionId, sessionId)
                        .eq(StringUtils.hasText(status), AgentConfirmation::getStatus, status)
                        .orderByDesc(AgentConfirmation::getId)
                        .last("limit 50"))
                .stream().map(ConfirmationVO::from).toList();
    }

    /**
     * 确认后执行写工具。必须走请求线程（TaskService 依赖登录上下文）。
     */
    @Transactional
    public ConfirmationVO decide(Long id, ConfirmCmd cmd) {
        Long orgId = currentUser.orgId();
        // 本地单机版 SQLite 不支持 FOR UPDATE；单人使用 + 事务内检查状态即可（重复点击看到 approved 直接拿回执）
        AgentConfirmation confirmation = confirmationMapper.selectOne(Wrappers.<AgentConfirmation>lambdaQuery()
                .eq(AgentConfirmation::getId, id));
        if (confirmation == null || !confirmation.getOrgId().equals(orgId)) {
            throw BizException.notFound("确认项");
        }
        // 只允许发起人本人确认；同组织其他成员不能代批（历史数据 userId 为空时按同组织放行）
        if (confirmation.getUserId() != null && !confirmation.getUserId().equals(currentUser.id())) {
            throw BizException.notFound("确认项");
        }
        boolean approve = Boolean.TRUE.equals(cmd.approve());
        String status = confirmation.getStatus();
        if (!"pending".equals(status)) {
            // 幂等：已成功的确认被重试/重复点击时直接返回同一回执，不会二次写入
            if (approve && "approved".equals(status)) {
                return ConfirmationVO.from(confirmation);
            }
            // 上次执行失败（未落任何写入）时允许重试
            if (!(approve && "failed".equals(status))) {
                throw new BizException(ErrorCode.INVALID_STATE, "该确认项已处理");
            }
        }
        if (!approve) {
            if ("pending".equals(status)) {
                confirmation.setStatus("rejected");
                confirmation.setResult("用户已拒绝");
                confirmation.setDecidedAt(OffsetDateTime.now());
                confirmationMapper.updateById(confirmation);
            }
            return ConfirmationVO.from(confirmation);
        }
        try {
            Executed done = execute(confirmation);
            confirmation.setStatus("approved");
            confirmation.setResult(done.result());
            confirmation.setResultRef(done.ref());
            confirmation.setResultId(done.refId());
        } catch (Exception ex) {
            confirmation.setStatus("failed");
            confirmation.setResult(ex instanceof BizException ? ex.getMessage() : "执行失败，请稍后重试");
            confirmation.setResultRef("");
            confirmation.setResultId(0L);
            log.warn("confirmation execute failed: {}", ex.getMessage());
        }
        confirmation.setDecidedAt(OffsetDateTime.now());
        confirmationMapper.updateById(confirmation);
        return ConfirmationVO.from(confirmation);
    }

    /** 执行回执：给人看的结果文字 + 可直达的业务对象引用（ref=task 时 refId=任务 id）。 */
    private record Executed(String result, String ref, long refId) {
        Executed(String result) {
            this(result, "", 0L);
        }
    }

    private static boolean isBlank(JsonNode args, String field) {
        return !args.hasNonNull(field) || args.path(field).asText("").isBlank();
    }

    private Executed execute(AgentConfirmation confirmation) throws Exception {
        JsonNode args = objectMapper.readTree(confirmation.getArguments());
        if (ToolRegistry.TOOL_CREATE_SKILL.equals(confirmation.getToolName())) {
            var skill = skillService.createProcedure(args.path("slug").asText(""), args.path("name").asText(""),
                    args.path("summary").asText(""), args.path("steps").asText(""));
            return new Executed("已保存技能「" + skill.getName() + "」，可以在后续对话中查找和使用。");
        }
        if (ToolRegistry.TOOL_REMEMBER.equals(confirmation.getToolName())) {
            String content = args.path("content").asText("").trim();
            if (content.isBlank()) {
                throw new BizException(ErrorCode.BAD_REQUEST, "记忆内容为空");
            }
            String kind = args.path("kind").asText("preference");
            if (kind.isBlank()) {
                kind = "preference";
            }
            if (kind.length() > 32) {
                kind = kind.substring(0, 32);
            }
            var memory = memoryService.create(new MemoryDtos.Create(kind, content, "agent"));
            return new Executed("已记住：" + memory.content());
        }
        if (ToolRegistry.TOOL_MARK_MAILS_READ.equals(confirmation.getToolName())) {
            JsonNode selected = args.path("mailIds");
            if (!selected.isArray() || selected.isEmpty() || selected.size() > 20) {
                throw new BizException(ErrorCode.BAD_REQUEST, "请选择 1–20 封邮件");
            }
            var ids = new LinkedHashSet<Long>();
            for (JsonNode item : selected) {
                if (!item.isIntegralNumber() || !item.canConvertToLong() || item.asLong() <= 0) {
                    throw new BizException(ErrorCode.BAD_REQUEST, "邮件编号无效");
                }
                ids.add(item.asLong());
            }
            int updated = mailMessageService.markRead(ids);
            return new Executed("工作台已将 " + updated + " 封邮件标为已读，" + (ids.size() - updated) + " 封原本已读。");
        }
        if (ToolRegistry.TOOL_CREATE_TASK.equals(confirmation.getToolName())) {
            String title = args.path("title").asText("").trim();
            if (title.isBlank()) {
                throw new BizException(ErrorCode.BAD_REQUEST, "任务标题为空");
            }
            if (title.length() > 255) {
                title = title.substring(0, 255);
            }
            String assignee = args.path("assignee").asText("").trim();
            String detail = args.path("detail").asText("");
            String source = args.path("source").asText("").trim();
            if (!source.isEmpty() && !detail.contains(source)) {
                detail = (detail.isBlank() ? "" : detail + "\n\n") + "来源：" + source;
            }
            LocalDate dueDate = null;
            if (!isBlank(args, "dueDate")) {
                try {
                    dueDate = LocalDate.parse(args.path("dueDate").asText("").trim());
                } catch (Exception ex) {
                    throw new BizException(ErrorCode.BAD_REQUEST, "截止日期格式应为 YYYY-MM-DD");
                }
            }
            String priority = args.path("priority").asText("中");
            if (priority.isBlank() || !List.of("高", "中", "低").contains(priority)) {
                priority = "中";
            }
            TaskVO created = taskService.create(new TaskCreateCmd(
                    title,
                    args.path("projectId").asLong(0),
                    detail,
                    assignee,
                    null,
                    priority,
                    dueDate,
                    0));
            return new Executed("任务已创建：" + created.title(), "task", created.id());
        }
        if (ToolRegistry.TOOL_UPDATE_TASK.equals(confirmation.getToolName())) {
            long taskId = args.path("taskId").asLong(0);
            if (taskId <= 0) {
                throw new BizException(ErrorCode.BAD_REQUEST, "taskId 为空");
            }
            var current = taskService.get(taskId);
            taskService.update(taskId, new TaskUpdateCmd(
                    null,
                    null,
                    null,
                    args.hasNonNull("status") ? args.path("status").asText() : null,
                    args.hasNonNull("priority") ? args.path("priority").asText() : null,
                    null,
                    null,
                    null,
                    current.version()));
            return new Executed("任务已更新：#" + taskId, "task", taskId);
        }
        throw new BizException(ErrorCode.BAD_REQUEST, "不支持的工具：" + confirmation.getToolName());
    }
}
