package cloud.xcy.workbench.agent.service;

import cloud.xcy.workbench.agent.llm.ChatModelClient;
import cloud.xcy.workbench.agent.llm.Completion;
import cloud.xcy.workbench.kb.service.MemoryRecallService;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.regex.Pattern;

/**
 * 从对话里自动抽取值得长期记住的偏好 / 规则 / 稳定事实。
 *
 * 只在用户的话里有「记住/以后/每次/默认/习惯/偏好」等信号时触发，避免每轮都额外调一次模型；
 * 抽取结果去重后写入 memories（source=auto-chat，source_type=chat，source_id=会话 id，confidence）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class MemoryExtractor {

    private static final Pattern SIGNAL = Pattern.compile(
            "记住|请记|以后|今后|每次|总是|从不|一律|默认|习惯|偏好|我喜欢|我不喜欢|不要|别再|必须");

    private static final String PROMPT = """
            你是研发管理者的长期记忆整理助手。根据这一轮对话，找出值得长期记住的「用户偏好 / 规则 / 稳定事实」。
            规则：只记用户明确表达或确认的、跨会话仍然有用的信息（称呼、工作习惯、默认项目、审批偏好、判断标准、措辞偏好等）；
            不要记一次性的任务内容、系统状态、助手自己说的话；最多 2 条；没有就给空数组。
            只返回 JSON：{"memories":[{"kind":"preference|rule|fact","content":"一句客观陈述，用「用户…」开头，不超过 200 字","confidence":0.7}]}
            """;

    private final JdbcTemplate db;
    private final ChatModelClient chatModel;
    private final MemoryRecallService memoryRecallService;
    private final ObjectMapper json = new ObjectMapper();

    /** 是否值得为这句话花钱做抽取：只有出现记忆信号才调用模型。 */
    public static boolean shouldExtract(String userMessage) {
        return userMessage != null && userMessage.length() >= 6 && SIGNAL.matcher(userMessage).find();
    }

    public void afterTurn(long orgId, long sessionId, String userMessage, String assistantReply) {
        if (!shouldExtract(userMessage) || !chatModel.enabled(orgId)) {
            return;
        }
        CompletableFuture.runAsync(() -> {
            try {
                extract(orgId, sessionId, userMessage, assistantReply);
            } catch (Exception ex) {
                log.warn("memory extract failed: {}", ex.getMessage());
            }
        });
    }

    public int extract(long orgId, long sessionId, String userMessage, String assistantReply) throws Exception {
        String reply = assistantReply == null ? "" : assistantReply;
        if (reply.length() > 1200) {
            reply = reply.substring(0, 1200);
        }
        Completion completion = chatModel.complete(List.of(
                Map.of("role", "system", "content", PROMPT),
                Map.of("role", "user", "content",
                        "用户说：" + userMessage + "\n\n助手答：" + reply)), null, orgId, null);
        JsonNode root = parse(completion == null ? "" : completion.content());
        if (root == null) {
            return 0;
        }
        int saved = 0;
        JsonNode items = root.path("memories");
        if (items.isArray()) {
            int idx = 0;
            for (JsonNode it : items) {
                if (idx >= 2) {
                    break;
                }
                String content = it.path("content").asText("").trim();
                if (content.length() < 6) {
                    continue;
                }
                if (content.length() > 200) {
                    content = content.substring(0, 200);
                }
                String kind = it.path("kind").asText("preference");
                if (!List.of("preference", "rule", "fact").contains(kind)) {
                    kind = "preference";
                }
                double confidence = it.path("confidence").asDouble(0.7);
                confidence = Math.max(0.3, Math.min(1.0, confidence));
                Integer duplicate = db.queryForObject(
                        "SELECT count(*) FROM memories WHERE org_id = ? AND lower(btrim(content)) = lower(btrim(?))",
                        Integer.class, orgId, content);
                idx++;
                if (duplicate != null && duplicate > 0) {
                    continue;
                }
                Long id = db.queryForObject("""
                        INSERT INTO memories (org_id, kind, content, source, source_type, source_id, confidence,
                                              use_count, created_at, updated_at)
                        VALUES (?, ?, ?, 'auto-chat', 'chat', ?, ?, 0, datetime('now'), datetime('now'))
                        RETURNING id
                        """, Long.class, orgId, kind, content, sessionId, confidence);
                if (id != null) {
                    memoryRecallService.embedAsync(id, content);
                    saved++;
                }
            }
        }
        if (saved > 0) {
            log.info("memory extracted org={} session={} saved={}", orgId, sessionId, saved);
        }
        return saved;
    }

    private JsonNode parse(String content) {
        if (content == null) {
            return null;
        }
        String s = content.trim();
        int start = s.indexOf('{');
        int last = s.lastIndexOf('}');
        if (start < 0 || last <= start) {
            return null;
        }
        try {
            return json.readTree(s.substring(start, last + 1));
        } catch (Exception ex) {
            return null;
        }
    }
}
