package cloud.xcy.workbench.agent.llm;

import cloud.xcy.workbench.ai.service.AiConfigService;
import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;
import java.util.stream.Stream;

/**
 * OpenAI 兼容的 chat completions 客户端。
 * 配置从数据库（ai_config）读取，数据库没配时回退 application.yml/env；
 * 不再在启动时固化 base-url/api-key/model。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class ChatModelClient {

    private final AiConfigService aiConfigService;
    private final ObjectMapper mapper = new ObjectMapper();
    private final HttpClient http = HttpClient.newBuilder()
            .connectTimeout(Duration.ofSeconds(10))
            .build();

    public boolean enabled(Long orgId) {
        return aiConfigService.resolve(orgId).enabled();
    }

    public String model(Long orgId) {
        return aiConfigService.resolve(orgId).model();
    }

    public void stream(List<Map<String, Object>> messages, Long orgId, String modelOverride,
                       Consumer<String> onDelta, Consumer<String> onThinking, Consumer<int[]> onUsage)
            throws IOException, InterruptedException {
        AiConfigService.Resolved cfg = requireConfig(orgId, modelOverride);
        Map<String, Object> body = Map.of(
                "model", cfg.model(),
                "messages", messages,
                "stream", true,
                "stream_options", Map.of("include_usage", true));
        HttpRequest request = HttpRequest.newBuilder(URI.create(url(cfg)))
                .timeout(Duration.ofSeconds(120))
                .header("Content-Type", "application/json")
                .header("Authorization", "Bearer " + cfg.apiKey())
                .POST(HttpRequest.BodyPublishers.ofString(mapper.writeValueAsString(body)))
                .build();
        HttpResponse<Stream<String>> response = http.send(request, HttpResponse.BodyHandlers.ofLines());
        if (response.statusCode() != 200) {
            String detail = response.body().limit(5).reduce("", (a, b) -> a + b);
            throw new IOException("chat upstream " + response.statusCode() + ": " + detail);
        }
        try (Stream<String> lines = response.body()) {
            lines.forEach(line -> handleLine(line, onDelta, onThinking, onUsage));
        }
    }

    public Completion complete(List<Map<String, Object>> messages, List<Map<String, Object>> tools, Long orgId,
                               String modelOverride)
            throws IOException, InterruptedException {
        AiConfigService.Resolved cfg = requireConfig(orgId, modelOverride);
        Map<String, Object> body = new java.util.HashMap<>();
        body.put("model", cfg.model());
        body.put("messages", messages);
        if (tools != null && !tools.isEmpty()) {
            body.put("tools", tools);
            body.put("tool_choice", "auto");
        }
        body.put("stream", false);
        HttpRequest request = HttpRequest.newBuilder(URI.create(url(cfg)))
                .timeout(Duration.ofSeconds(120))
                .header("Content-Type", "application/json")
                .header("Authorization", "Bearer " + cfg.apiKey())
                .POST(HttpRequest.BodyPublishers.ofString(mapper.writeValueAsString(body)))
                .build();
        HttpResponse<String> response = http.send(request, HttpResponse.BodyHandlers.ofString());
        if (response.statusCode() != 200) {
            throw new IOException("chat upstream " + response.statusCode() + ": " + response.body());
        }
        JsonNode root = mapper.readTree(response.body());
        JsonNode message = root.path("choices").path(0).path("message");
        String content = message.path("content").asText("");
        List<Completion.ToolCall> calls = new java.util.ArrayList<>();
        for (JsonNode call : message.path("tool_calls")) {
            calls.add(new Completion.ToolCall(
                    call.path("id").asText(),
                    call.path("function").path("name").asText(),
                    call.path("function").path("arguments").asText("{}")));
        }
        // 兼容：模型偶尔把工具调用写进 content（DSML 标记）而不是结构化 tool_calls。
        // 不处理的话这段 XML 会原样显示给用户、工具也没真正执行。
        if (calls.isEmpty() && content != null && content.contains("DSML")) {
            List<Completion.ToolCall> parsed = DsmlToolCalls.parse(content, mapper);
            if (!parsed.isEmpty()) {
                calls.addAll(parsed);
                content = "";
            }
        }
        JsonNode usage = root.path("usage");
        return new Completion(content, calls,
                usage.path("prompt_tokens").asInt(0),
                usage.path("completion_tokens").asInt(0));
    }

    private AiConfigService.Resolved requireConfig(Long orgId, String modelOverride) {
        AiConfigService.Resolved base = aiConfigService.resolve(orgId);
        if (!base.enabled()) {
            throw new BizException(ErrorCode.INVALID_STATE, "未配置 AI 模型，请到 设置 → 服务端连接 → AI 配置 保存");
        }
        if (modelOverride != null && !modelOverride.isBlank()) {
            return new AiConfigService.Resolved(base.baseUrl(), base.apiKey(), modelOverride, true);
        }
        return base;
    }

    private static String url(AiConfigService.Resolved cfg) {
        String base = cfg.baseUrl() == null ? "" : cfg.baseUrl();
        if (base.endsWith("/")) base = base.substring(0, base.length() - 1);
        return base + "/chat/completions";
    }

    private void handleLine(String line, Consumer<String> onDelta, Consumer<String> onThinking,
                            Consumer<int[]> onUsage) {
        if (line == null || !line.startsWith("data:")) {
            return;
        }
        String payload = line.substring(5).trim();
        if (payload.isEmpty() || "[DONE]".equals(payload)) {
            return;
        }
        try {
            JsonNode node = mapper.readTree(payload);
            JsonNode choices = node.path("choices");
            if (choices.isArray() && !choices.isEmpty()) {
                JsonNode deltaNode = choices.get(0).path("delta");
                String reasoning = deltaNode.path("reasoning_content").asText("");
                if (!reasoning.isEmpty()) {
                    onThinking.accept(reasoning);
                }
                String delta = deltaNode.path("content").asText("");
                if (!delta.isEmpty()) {
                    onDelta.accept(delta);
                }
            }
            JsonNode usage = node.path("usage");
            if (!usage.isMissingNode() && usage.has("prompt_tokens")) {
                onUsage.accept(new int[]{
                        usage.path("prompt_tokens").asInt(0),
                        usage.path("completion_tokens").asInt(0)});
            }
        } catch (Exception ex) {
            log.debug("skip unparsable sse line: {}", ex.getMessage());
        }
    }
}
