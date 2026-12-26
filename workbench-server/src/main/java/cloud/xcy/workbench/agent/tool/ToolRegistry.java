package cloud.xcy.workbench.agent.tool;

import cloud.xcy.workbench.kb.mapper.MemoryMapper;
import cloud.xcy.workbench.kb.service.KbSearchService;
import cloud.xcy.workbench.kb.service.MemoryRecallService;
import cloud.xcy.workbench.kb.domain.Memory;
import cloud.xcy.workbench.mail.domain.Mail;
import cloud.xcy.workbench.mail.mapper.MailMapper;
import cloud.xcy.workbench.kb.vo.SearchHitVO;
import cloud.xcy.workbench.skill.domain.Skill;
import cloud.xcy.workbench.skill.mapper.SkillMapper;
import cloud.xcy.workbench.work.domain.Project;
import cloud.xcy.workbench.work.domain.TaskItem;
import cloud.xcy.workbench.work.mapper.ProjectMapper;
import cloud.xcy.workbench.work.mapper.TaskMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;
import org.springframework.util.StringUtils;

import java.time.LocalDate;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;

/**
 * 工具注册表。只读工具用 mapper + 显式 orgId 执行，避免异步线程依赖登录上下文。
 * 写工具不在这里执行，由 ConfirmationService 在请求线程（有登录上下文）确认后执行。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class ToolRegistry {

    private final ProjectMapper projectMapper;
    private final TaskMapper taskMapper;
    private final KbSearchService kbSearchService;
    private final MailMapper mailMapper;
    private final SkillMapper skillMapper;
    private final MemoryMapper memoryMapper;
    private final MemoryRecallService memoryRecallService;
    private final ObjectMapper objectMapper = new ObjectMapper();

    public static final String TOOL_LIST_PROJECTS = "list_projects";
    public static final String TOOL_LIST_TASKS = "list_tasks";
    public static final String TOOL_SEARCH_KNOWLEDGE = "search_knowledge";
    public static final String TOOL_CREATE_TASK = "create_task";
    public static final String TOOL_UPDATE_TASK = "update_task";
    public static final String TOOL_LIST_MAILS = "list_mails";
    public static final String TOOL_MARK_MAILS_READ = "mark_mails_read";
    public static final String TOOL_FIND_SKILLS = "find_skills";
    public static final String TOOL_LOAD_SKILL = "load_skill";
    public static final String TOOL_CREATE_SKILL = "create_skill";
    public static final String TOOL_RECALL = "recall";
    public static final String TOOL_REMEMBER = "remember";
    public static final String TOOL_SUGGEST = "suggest_next";

    public List<ToolSpec> specs() {
        return List.of(
                new ToolSpec(TOOL_LIST_PROJECTS, "列出当前工作空间的项目（最多 10 条）",
                        object(Map.of("limit", prop("integer", "返回条数，默认 5")), List.of()),
                        ToolSpec.Risk.READ),
                new ToolSpec(TOOL_LIST_TASKS, "列出当前工作空间的任务，可按状态、负责人、截止日过滤；返回负责人、截止日、所属项目",
                        object(Map.of(
                                "status", prop("string", "任务状态，如 待办/进行中/已完成"),
                                "assignee", prop("string", "负责人姓名，比如 deepseek"),
                                "due", prop("string", "截止日筛选：today=今天到期，overdue=已逾期，空=不限"),
                                "limit", prop("integer", "返回条数，默认 5，最多 20")), List.of()),
                        ToolSpec.Risk.READ),
                new ToolSpec(TOOL_SEARCH_KNOWLEDGE, "检索知识库（项目文档、会议纪要、汇报、沟通、AI 记忆）。结果含 documentId；引用原文时用 Markdown 链接 [《标题》](workbench://kb/document/<documentId>)。",
                        object(Map.of(
                                "query", prop("string", "检索词"),
                                "topK", prop("integer", "返回条数，默认 4")), List.of("query")),
                        ToolSpec.Risk.READ),
                new ToolSpec(TOOL_LIST_MAILS, "查看邮箱收件箱（服务端已接入 IMAP 收信），可按关键词或未读过滤",
                        object(Map.of(
                                "mailId", prop("integer", "已明确指定的邮件 ID"),
                                "keyword", prop("string", "按主题或发件人过滤，可为空"),
                                "unreadOnly", prop("boolean", "只看未读，默认 false"),
                                "limit", prop("integer", "返回条数，默认 5")), List.of()),
                        ToolSpec.Risk.READ),
                new ToolSpec(TOOL_MARK_MAILS_READ, "把已经通过收件箱查询明确识别的邮件标为已读；提交后由本人确认",
                        object(Map.of("mailIds", Map.of("type", "array", "items", Map.of("type", "integer"),
                                "minItems", 1, "maxItems", 20, "description", "list_mails 返回的具体邮件 ID")),
                                List.of("mailIds")), ToolSpec.Risk.WRITE),
                new ToolSpec(TOOL_FIND_SKILLS, "查询当前工作空间已启用的技能索引，获取技能 ID、用途和名称",
                        object(Map.of("query", prop("string", "按技能名称、标识或简介查询，可为空")), List.of()),
                        ToolSpec.Risk.READ),
                new ToolSpec(TOOL_LOAD_SKILL, "通过技能 ID 读取步骤。技能是可复用的流程，无法增加工具权限",
                        object(Map.of("id", prop("integer", "find_skills 返回的技能 ID")), List.of("id")),
                        ToolSpec.Risk.READ),
                new ToolSpec(TOOL_CREATE_SKILL, "把已验证的办公流程保存为技能，需本人确认。技能只记录步骤，不创建新接口或授权",
                        object(Map.of("slug", prop("string", "简短英文小写标识，如 triage-inbox"),
                                "name", prop("string", "显示名称"), "summary", prop("string", "一句话用途"),
                                "steps", prop("string", "可复用步骤，列出所需的现有工具和适用条件")),
                                List.of("slug", "name", "summary", "steps")), ToolSpec.Risk.WRITE),
                new ToolSpec(TOOL_CREATE_TASK, "创建一条任务，需要用户确认后执行；可带负责人、截止日、详情和来源",
                        object(Map.of(
                                "title", prop("string", "任务标题"),
                                "priority", prop("string", "优先级：高/中/低"),
                                "projectId", prop("integer", "所属项目 id，可为空"),
                                "assignee", prop("string", "负责人姓名；不确定就留空"),
                                "dueDate", prop("string", "截止日期 YYYY-MM-DD；不确定就留空"),
                                "detail", prop("string", "任务描述 / 下一步"),
                                "source", prop("string", "来源，如：邮件「主题」/ 会议「标题」")), List.of("title")),
                        ToolSpec.Risk.WRITE),
                new ToolSpec(TOOL_UPDATE_TASK, "更新任务的状态或优先级，需要用户确认后执行",
                        object(Map.of(
                                "taskId", prop("integer", "任务 id"),
                                "status", prop("string", "新状态：待办/进行中/待评审/已完成"),
                                "priority", prop("string", "新优先级：高/中/低")), List.of("taskId")),
                        ToolSpec.Risk.WRITE),
                new ToolSpec(TOOL_RECALL, "查询长期记忆：用户偏好、判断标准、长期约定",
                        object(Map.of(
                                "query", prop("string", "按内容关键词查询，可为空则返回最近的记忆"),
                                "limit", prop("integer", "返回条数，默认 5")), List.of()),
                        ToolSpec.Risk.READ),
                new ToolSpec(TOOL_REMEMBER, "把用户的偏好、判断标准或长期约定记入长期记忆（需本人确认，下次对话自动生效）",
                        object(Map.of(
                                "content", prop("string", "要记住的内容，用一句客观的话写清"),
                                "kind", prop("string", "类型：preference/rule/fact，默认 preference")),
                                List.of("content")),
                        ToolSpec.Risk.WRITE),
                new ToolSpec(TOOL_SUGGEST, "给用户一个主动建议，会展示为可采纳/可忽略的建议卡片；没有值得说的就不要调用",
                        object(Map.of(
                                "text", prop("string", "建议内容，一句具体的话"),
                                "action", prop("string", "可选的下一步动作，一句话")),
                                List.of("text")),
                        ToolSpec.Risk.READ));
    }

    public ToolSpec find(String name) {
        return specs().stream().filter(spec -> spec.name().equals(name)).findFirst().orElse(null);
    }

    public String executeRead(String name, String argumentsJson, Long orgId) {
        try {
            var args = StringUtils.hasText(argumentsJson)
                    ? objectMapper.readTree(argumentsJson)
                    : objectMapper.createObjectNode();
            return switch (name) {
                case TOOL_LIST_PROJECTS -> listProjects(args.path("limit").asInt(5), orgId);
                case TOOL_LIST_TASKS -> listTasks(args.path("status").asText(""), args.path("assignee").asText(""),
                        args.path("due").asText(""), args.path("limit").asInt(5), orgId);
                case TOOL_LIST_MAILS -> listMails(args.path("keyword").asText(""),
                        args.path("unreadOnly").asBoolean(false), args.path("limit").asInt(5), orgId, args.path("mailId").asLong(0));
                case TOOL_FIND_SKILLS -> findSkills(args.path("query").asText(""), orgId);
                case TOOL_LOAD_SKILL -> loadSkill(args.path("id").asLong(0), orgId);
                case TOOL_SEARCH_KNOWLEDGE -> searchKnowledge(args.path("query").asText(""),
                        args.path("topK").asInt(4), orgId);
                case TOOL_RECALL -> recallMemories(args.path("query").asText(""),
                        args.path("limit").asInt(5), orgId);
                default -> "{\"error\":\"unknown tool\"}";
            };
        } catch (Exception ex) {
            log.warn("tool {} failed: {}", name, ex.getMessage());
            return "{\"error\":\"工具执行失败\"}";
        }
    }

    private String listProjects(int limit, Long orgId) throws Exception {
        List<Project> rows = projectMapper.selectList(Wrappers.<Project>lambdaQuery()
                .eq(Project::getOrgId, orgId)
                .orderByDesc(Project::getUpdatedAt)
                .last("limit " + clamp(limit, 1, 10)));
        return objectMapper.writeValueAsString(rows.stream().map(p -> Map.of(
                "id", p.getId(), "name", p.getName(),
                "status", p.getStatus() == null ? "" : p.getStatus(),
                "progress", p.getProgress() == null ? 0 : p.getProgress())).toList());
    }

    private String listTasks(String status, String assignee, String due, int limit, Long orgId) throws Exception {
        LocalDate today = LocalDate.now();
        boolean onlyToday = "today".equalsIgnoreCase(due.trim());
        boolean onlyOverdue = "overdue".equalsIgnoreCase(due.trim());
        List<TaskItem> rows = taskMapper.selectList(Wrappers.<TaskItem>lambdaQuery()
                .eq(TaskItem::getOrgId, orgId)
                .eq(StringUtils.hasText(status), TaskItem::getStatus, status)
                .eq(StringUtils.hasText(assignee), TaskItem::getAssignee, assignee.trim())
                .eq(onlyToday, TaskItem::getDueDate, today)
                .lt(onlyOverdue, TaskItem::getDueDate, today)
                .in(onlyOverdue, TaskItem::getStatus, List.of("待办", "进行中", "待评审"))
                .orderByAsc(onlyToday, TaskItem::getDueDate)
                .orderByDesc(TaskItem::getUpdatedAt)
                .last("limit " + clamp(limit, 1, 20)));
        Set<Long> projectIds = rows.stream().map(TaskItem::getProjectId)
                .filter(id -> id != null && id > 0).collect(Collectors.toSet());
        Map<Long, String> projectNames = new HashMap<>();
        if (!projectIds.isEmpty()) {
            projectMapper.selectList(Wrappers.<Project>lambdaQuery()
                            .eq(Project::getOrgId, orgId).in(Project::getId, projectIds))
                    .forEach(p -> projectNames.put(p.getId(), p.getName()));
        }
        List<Map<String, Object>> out = new ArrayList<>();
        for (TaskItem t : rows) {
            Map<String, Object> m = new LinkedHashMap<>();
            m.put("id", t.getId());
            m.put("title", t.getTitle());
            m.put("status", t.getStatus() == null ? "" : t.getStatus());
            m.put("priority", t.getPriority() == null ? "" : t.getPriority());
            m.put("assignee", t.getAssignee() == null ? "" : t.getAssignee());
            m.put("dueDate", t.getDueDate() == null ? "" : t.getDueDate().toString());
            m.put("projectId", t.getProjectId() == null ? 0L : t.getProjectId());
            m.put("project", projectNames.getOrDefault(t.getProjectId(), ""));
            if (StringUtils.hasText(t.getDetail())) {
                m.put("detail", truncate(t.getDetail(), 160));
            }
            out.add(m);
        }
        return objectMapper.writeValueAsString(out);
    }

    private String listMails(String keyword, boolean unreadOnly, int limit, Long orgId, long mailId) throws Exception {
        List<Mail> rows = mailMapper.selectList(Wrappers.<Mail>lambdaQuery()
                .eq(Mail::getOrgId, orgId)
                .eq(Mail::getFolder, "收件箱")
                .eq(mailId > 0, Mail::getId, mailId)
                .eq(unreadOnly, Mail::getIsRead, 0)
                .and(StringUtils.hasText(keyword), w -> w
                        .like(Mail::getSubject, keyword)
                        .or()
                        .like(Mail::getFromAddr, keyword))
                .orderByDesc(Mail::getMailDate)
                .last("limit " + clamp(limit, 1, 10)));
        return objectMapper.writeValueAsString(rows.stream().map(m -> Map.of(
                "id", m.getId(),
                "subject", m.getSubject() == null ? "" : m.getSubject(),
                "from", (m.getFromName() == null || m.getFromName().isBlank())
                        ? (m.getFromAddr() == null ? "" : m.getFromAddr())
                        : m.getFromName(),
                "date", m.getMailDate() == null ? "" : m.getMailDate().toString(),
                "read", m.getIsRead() != null && m.getIsRead() == 1,
                "folder", m.getFolder() == null ? "" : m.getFolder())).toList());
    }

    private String searchKnowledge(String query, int topK, Long orgId) throws Exception {
        if (!StringUtils.hasText(query)) {
            return "[]";
        }
        List<SearchHitVO> hits = kbSearchService.searchInOrg(orgId, null, query, clamp(topK, 1, 8));
        return objectMapper.writeValueAsString(hits.stream().map(h -> Map.of(
                "documentId", h.documentId() == null ? 0L : h.documentId(),
                "title", h.title() == null ? "" : h.title(),
                "snippet", truncate(h.snippet(), 200))).toList());
    }

    private String findSkills(String query, Long orgId) throws Exception {
        return objectMapper.writeValueAsString(skillMapper.selectList(Wrappers.<Skill>lambdaQuery()
                        .eq(Skill::getOrgId, orgId).eq(Skill::getEnabled, 1)
                        .and(StringUtils.hasText(query), w -> w.like(Skill::getName, query)
                                .or().like(Skill::getSlug, query).or().like(Skill::getSummary, query))
                        .orderByDesc(Skill::getUpdatedAt).last("limit 12")).stream()
                .map(skill -> Map.of("id", skill.getId(), "name", skill.getName(),
                        "summary", truncate(skill.getSummary(), 160),
                        "whenToUse", truncate(skill.getWhenToUse(), 160))).toList());
    }

    private String loadSkill(long id, Long orgId) throws Exception {
        Skill skill = skillMapper.selectOne(Wrappers.<Skill>lambdaQuery().eq(Skill::getId, id)
                .eq(Skill::getOrgId, orgId).eq(Skill::getEnabled, 1));
        if (skill == null) { return "{\"error\":\"没有找到已启用的技能\"}"; }
        return objectMapper.writeValueAsString(Map.of("id", id, "name", skill.getName(),
                "steps", truncate(skill.getSteps(), 8000), "tools", truncate(skill.getTools(), 400)));
    }

    private String recallMemories(String query, int limit, Long orgId) throws Exception {
        // 语义召回优先（embedding 不可用时自动降级关键词），query 为空取最近的记忆
        List<Memory> rows = memoryRecallService.recall(orgId, query, clamp(limit, 1, 10));
        return objectMapper.writeValueAsString(rows.stream().map(m -> Map.of(
                "id", m.getId(),
                "kind", m.getKind() == null ? "" : m.getKind(),
                "content", m.getContent() == null ? "" : m.getContent(),
                "source", m.getSource() == null ? "" : m.getSource(),
                "confidence", m.getConfidence() == null ? 1.0 : m.getConfidence())).toList());
    }

    private static Map<String, Object> object(Map<String, Object> properties, List<String> required) {
        return Map.of("type", "object", "properties", properties, "required", required);
    }

    private static Map<String, Object> prop(String type, String description) {
        return Map.of("type", type, "description", description);
    }

    private static int clamp(int value, int min, int max) {
        return Math.min(Math.max(value, min), max);
    }

    private static String truncate(String text, int max) {
        if (text == null) {
            return "";
        }
        return text.length() > max ? text.substring(0, max) : text;
    }

    private static String escape(String text) {
        return text == null ? "" : text.replace("\"", "'").replace("\n", " ");
    }
}
