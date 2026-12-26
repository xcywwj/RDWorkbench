package cloud.xcy.workbench.agent.service;

import cloud.xcy.workbench.agent.domain.ChatMessage;
import cloud.xcy.workbench.agent.domain.ChatSession;
import cloud.xcy.workbench.agent.llm.ChatModelClient;
import cloud.xcy.workbench.agent.llm.Completion;
import cloud.xcy.workbench.agent.mapper.ChatMessageMapper;
import cloud.xcy.workbench.agent.mapper.ChatSessionMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * 会话上下文管理（Hermes 式 compaction）。
 *
 * 规则：
 * 1) 只有最近一段原文进模型，按字符预算从后往前取，避免长会话把上下文和费用打满；
 * 2) 被挤出去的更早消息，累积成一段「会话摘要」存进 chat_sessions.summary，
 *    下次请求以 system 消息带上，保证长会话仍有连续性；
 * 3) 摘要失败时退回上一版摘要，不阻塞正常对话。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class ConversationCompactor {

    private static final String SUMMARY_PROMPT = """
            你是对话摘要器。把下面的历史对话压缩成要点，供后续继续对话使用。
            要求：
            - 保留：用户的目标与偏好、已确认的结论/决策、关键数据（人名/项目/时间/数字）、未完成的待办；
            - 丢弃：寒暄、重复内容、模型的思考过程、已被推翻的中间方案；
            - 用简洁的中文条目，不要添加原文没有的信息；
            - 总长度不超过 %d 字。
            """;

    private final ChatMessageMapper messageMapper;
    private final ChatSessionMapper sessionMapper;
    private final ChatModelClient chatModel;

    /** 最近原文的字符预算（约 6–8k token）；超出部分压缩。 */
    @Value("${wb.agent.history-max-chars:20000}")
    private int historyMaxChars;

    /** 摘要最大字符数。 */
    @Value("${wb.agent.summary-max-chars:3000}")
    private int summaryMaxChars;

    /** 单次压缩最多处理的历史字符数，避免一次调用过大。 */
    @Value("${wb.agent.compact-batch-chars:12000}")
    private int compactBatchChars;

    @Value("${wb.agent.compact-enabled:true}")
    private boolean compactEnabled;

    public record Context(String summary, List<ChatMessage> recent) {
    }

    /**
     * 取本次请求需要的上下文：可能触发一次摘要压缩并写回会话。
     */
    @Transactional
    public Context load(ChatSession session, Long orgId) {
        List<ChatMessage> all = messageMapper.selectList(Wrappers.<ChatMessage>lambdaQuery()
                .eq(ChatMessage::getSessionId, session.getId())
                .orderByAsc(ChatMessage::getId));
        if (all.isEmpty()) {
            return new Context("", List.of());
        }

        // 从最新往回累计字符，确定原文保留的起点
        int start = 0;
        int chars = 0;
        for (int i = all.size() - 1; i >= 0; i--) {
            chars += length(all.get(i).getContent());
            if (chars > historyMaxChars) {
                start = i + 1;
                break;
            }
        }
        List<ChatMessage> recent = new ArrayList<>(all.subList(start, all.size()));

        String summary = session.getSummary() == null ? "" : session.getSummary();
        // 晨报/工作总结这类归档会话只堆报告，不做对话摘要
        boolean archive = "archive".equals(session.getKind());
        if (!compactEnabled || archive || start == 0) {
            return new Context(archive ? "" : summary, recent);
        }

        long upto = session.getSummaryUptoId() == null ? 0L : session.getSummaryUptoId();
        int cutoffId = start - 1;
        List<ChatMessage> toCompact = all.subList(0, start).stream()
                .filter(m -> m.getId() != null && m.getId() > upto)
                .toList();
        if (toCompact.isEmpty()) {
            return new Context(summary, recent);
        }

        // 触发条件：待压缩内容足够多，避免每轮都调用一次摘要模型
        int compactChars = toCompact.stream().mapToInt(m -> length(m.getContent())).sum();
        if (compactChars < 2000 && toCompact.size() < 8) {
            return new Context(summary, recent);
        }

        String merged = summarize(summary, toCompact, orgId);
        if (merged != null) {
            session.setSummary(merged);
            session.setSummaryUptoId(all.get(cutoffId).getId());
            sessionMapper.updateById(session);
            summary = merged;
        }
        return new Context(summary, recent);
    }

    private String summarize(String previous, List<ChatMessage> messages, Long orgId) {
        try {
            StringBuilder input = new StringBuilder();
            if (!previous.isBlank()) {
                input.append("已有摘要：\n").append(previous).append("\n\n新增历史对话：\n");
            }
            int budget = compactBatchChars;
            for (ChatMessage m : messages) {
                String line = roleName(m.getRole()) + "：" + nullToEmpty(m.getContent()) + "\n";
                if (line.length() > budget) {
                    line = line.substring(0, budget);
                }
                input.append(line);
                budget -= line.length();
                if (budget <= 0) {
                    break;
                }
            }
            List<Map<String, Object>> prompt = List.of(
                    Map.of("role", "system", "content", String.format(SUMMARY_PROMPT, summaryMaxChars)),
                    Map.of("role", "user", "content", input.toString()));
            Completion completion = chatModel.complete(prompt, null, orgId, null);
            String text = completion.content() == null ? "" : completion.content().trim();
            if (text.isEmpty()) {
                return null;
            }
            return text.length() > summaryMaxChars ? text.substring(0, summaryMaxChars) : text;
        } catch (Exception ex) {
            log.warn("conversation compaction failed: {}", ex.getMessage());
            return null;
        }
    }

    private static String roleName(String role) {
        return switch (role == null ? "" : role) {
            case "user" -> "用户";
            case "assistant" -> "助手";
            default -> "系统";
        };
    }

    private static int length(String text) {
        return text == null ? 0 : text.length();
    }

    private static String nullToEmpty(String text) {
        return text == null ? "" : text;
    }
}
