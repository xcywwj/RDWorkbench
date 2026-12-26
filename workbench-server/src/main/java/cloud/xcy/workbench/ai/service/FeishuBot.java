package cloud.xcy.workbench.ai.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.Map;

/**
 * 飞书机器人发送（HTTP API）。配置来自 feishu_config（加密）。
 * 长连接收消息需要 lark-oapi WSClient，另行接入；这里先把「发」打通。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class FeishuBot {

    private final FeishuConfigService configService;
    private final ObjectMapper mapper = new ObjectMapper();
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(8)).build();

    public String tenantToken(Long orgId) throws Exception {
        FeishuConfigService.Resolved cfg = configService.resolve(orgId);
        if (!cfg.enabled() || cfg.appId().isBlank() || cfg.appSecret().isBlank()) {
            throw new IllegalStateException("飞书配置未启用或不完整");
        }
        String body = mapper.writeValueAsString(Map.of("app_id", cfg.appId(), "app_secret", cfg.appSecret()));
        HttpRequest req = HttpRequest.newBuilder(URI.create("https://open.feishu.cn/open-apis/auth/v3/tenant_access_token/internal"))
                .timeout(Duration.ofSeconds(15))
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(body))
                .build();
        HttpResponse<String> resp = http.send(req, HttpResponse.BodyHandlers.ofString());
        JsonNode node = mapper.readTree(resp.body());
        if (node.path("code").asInt(-1) != 0) {
            throw new IllegalStateException("飞书 token 失败: " + node.path("msg").asText());
        }
        return node.path("tenant_access_token").asText();
    }

    public void sendText(Long orgId, String chatId, String text) throws Exception {
        String token = tenantToken(orgId);
        String content = mapper.writeValueAsString(Map.of("text", text));
        String body = mapper.writeValueAsString(Map.of(
                "receive_id", chatId, "msg_type", "text", "content", content));
        HttpRequest req = HttpRequest.newBuilder(URI.create("https://open.feishu.cn/open-apis/im/v1/messages?receive_id_type=chat_id"))
                .timeout(Duration.ofSeconds(15))
                .header("Content-Type", "application/json")
                .header("Authorization", "Bearer " + token)
                .POST(HttpRequest.BodyPublishers.ofString(body))
                .build();
        HttpResponse<String> resp = http.send(req, HttpResponse.BodyHandlers.ofString());
        JsonNode node = mapper.readTree(resp.body());
        if (node.path("code").asInt(-1) != 0) {
            throw new IllegalStateException("飞书发送失败: " + node.path("msg").asText());
        }
        log.info("feishu message sent to {}", chatId);
    }
}
