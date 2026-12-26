package cloud.xcy.workbench.push.client;

import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.MediaType;
import org.springframework.http.client.SimpleClientHttpRequestFactory;
import org.springframework.stereotype.Component;
import org.springframework.util.LinkedMultiValueMap;
import org.springframework.util.StringUtils;
import org.springframework.web.client.RestClient;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.nio.file.Path;
import java.time.Instant;

/**
 * 华为 Push Kit 服务端发送。
 *
 * HarmonyOS NEXT/5.x 使用 V3 接口与项目级服务账号私钥签发的 JWT；
 * 旧 V1 的 OAuth access_token 方式只保留给历史接口，不能再用于 HarmonyOS 推送。
 */
@Slf4j
@Component
public class HuaweiPushClient {

    private static final String OAUTH_URL = "https://oauth-login.cloud.huawei.com/oauth2/v3/token";
    private static final String PUSH_URL = "https://push-api.cloud.huawei.com/v1/%s/messages:send";
    private static final long TOKEN_TTL_MS = 50 * 60 * 1000L;

    private final boolean enabled;
    private final String appId;
    private final HuaweiPushCredentials workCredentials;
    private final String clientId;
    private final String clientSecret;
    private final RestClient http;

    private volatile String accessToken = "";
    private volatile long accessTokenExpireAt = 0L;

    public HuaweiPushClient(@Value("${wb.push.enabled:false}") boolean enabled,
                            @Value("${wb.push.app-id:}") String appId,
                            @Value("${wb.push.service-account-file:}") String serviceAccountFile,
                            @Value("${wb.push.client-id:}") String clientId,
                            @Value("${wb.push.client-secret:}") String clientSecret) {
        this.enabled = enabled;
        this.appId = appId;
        this.workCredentials = loadWorkCredentials(serviceAccountFile);
        this.clientId = clientId;
        this.clientSecret = clientSecret;
        SimpleClientHttpRequestFactory factory = new SimpleClientHttpRequestFactory();
        factory.setConnectTimeout(5000);
        factory.setReadTimeout(10000);
        this.http = RestClient.builder().requestFactory(factory).build();
    }

    public boolean configured() {
        return enabled && StringUtils.hasText(appId)
                && StringUtils.hasText(clientId) && StringUtils.hasText(clientSecret);
    }

    public boolean workConfigured() {
        return enabled && workCredentials != null;
    }

    private static HuaweiPushCredentials loadWorkCredentials(String path) {
        if (!StringUtils.hasText(path)) { return null; }
        try {
            return HuaweiPushCredentials.from(Path.of(path));
        } catch (Exception ex) {
            log.warn("Cannot load Huawei V3 service account: {}: {}",
                    ex.getClass().getSimpleName(), ex.getMessage());
            return null;
        }
    }

    public String sendWork(List<String> tokens, long orgId, long notificationId, String title, boolean test) {
        if (!workConfigured()) { return "缺少华为 V3 服务账号密钥或推送未启用"; }
        if (tokens.isEmpty()) { return "没有已注册的鸿蒙设备"; }
        Map<String, Object> clickAction;
        if (notificationId > 0) {
            String uri = "rdworkbench://notification/" + orgId + "/" + notificationId;
            clickAction = Map.of("actionType", 1, "uri", uri, "data", Map.of("notificationRoute", uri));
        } else {
            clickAction = Map.of("actionType", 0);
        }
        Map<String, Object> notification = Map.of(
                "category", test ? "MARKETING" : "WORK", "title", title, "body", "打开研发工作台查看事项",
                "clickAction", clickAction);
        Map<String, Object> request = new HashMap<>();
        request.put("payload", Map.of("notification", notification));
        request.put("target", Map.of("token", tokens));
        if (test) { request.put("pushOptions", Map.of("testMessage", true)); }
        try {
            @SuppressWarnings("unchecked")
            Map<String, Object> reply = http.post()
                    .uri("https://push-api.cloud.huawei.com/v3/{projectId}/messages:send", workCredentials.projectId())
                    .header("Authorization", "Bearer " + workCredentials.token(Instant.now()))
                    .header("push-type", "0")
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(request)
                    .retrieve().body(Map.class);
            String code = reply == null ? "empty" : String.valueOf(reply.get("code"));
            if ("80000000".equals(code)) {
                return "";
            }
            String message = reply == null ? "" : String.valueOf(reply.getOrDefault("msg", ""));
            String requestId = reply == null ? "" : String.valueOf(reply.getOrDefault("requestId", ""));
            String detail = "Huawei response code " + code + " " + message;
            if (StringUtils.hasText(requestId) && !"null".equals(requestId)) {
                detail += " (requestId " + requestId + ")";
            }
            return detail.length() > 400 ? detail.substring(0, 400) : detail;
        } catch (org.springframework.web.client.RestClientResponseException ex) {
            return "Huawei HTTP " + ex.getStatusCode().value() + " " + ex.getResponseBodyAsString()
                    .replaceAll("[A-Za-z0-9_:/+=-]{40,}", "[redacted]");
        } catch (Exception ex) {
            return "Huawei request failed: " + ex.getClass().getSimpleName();
        }
    }

    /** 返回空串表示成功，否则是失败原因（会写进接口返回，便于排查）。 */
    public String send(List<String> tokens, String title, String body, String route) {
        if (!configured()) {
            return "推送未配置：需要 WB_PUSH_CLIENT_ID / WB_PUSH_CLIENT_SECRET";
        }
        if (tokens.isEmpty()) {
            return "没有已注册的设备";
        }
        try {
            Map<String, Object> android = new HashMap<>();
            android.put("collapse_key", -1);
            android.put("urgency", "HIGH");
            android.put("category", "IM");
            android.put("ttl", "86400s");
            android.put("click_action", Map.of("type", 1));

            Map<String, Object> notification = new HashMap<>();
            notification.put("title", title);
            notification.put("body", body);

            Map<String, Object> message = new HashMap<>();
            message.put("token", tokens);
            message.put("notification", notification);
            message.put("data", "{\"route\":\"" + route + "\"}");
            message.put("android", android);

            Map<String, Object> payload = new HashMap<>();
            payload.put("validate_only", false);
            payload.put("message", message);

            @SuppressWarnings("unchecked")
            Map<String, Object> resp = http.post()
                    .uri(PUSH_URL.formatted(appId))
                    .header("Authorization", "Bearer " + accessToken())
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(payload)
                    .retrieve()
                    .body(Map.class);
            Object code = resp == null ? null : resp.get("code");
            if (code != null && "80000000".equals(code.toString())) {
                return "";
            }
            log.warn("push failed: {}", resp);
            return "华为返回失败：" + resp;
        } catch (Exception ex) {
            log.warn("push call failed: {}", ex.getMessage());
            return "调用华为推送失败：" + ex.getMessage();
        }
    }

    private String accessToken() {
        long now = System.currentTimeMillis();
        if (StringUtils.hasText(accessToken) && now < accessTokenExpireAt) {
            return accessToken;
        }
        LinkedMultiValueMap<String, String> form = new LinkedMultiValueMap<>();
        form.add("grant_type", "client_credentials");
        form.add("client_id", clientId);
        form.add("client_secret", clientSecret);
        @SuppressWarnings("unchecked")
        Map<String, Object> resp = http.post()
                .uri(OAUTH_URL)
                .contentType(MediaType.APPLICATION_FORM_URLENCODED)
                .body(form)
                .retrieve()
                .body(Map.class);
        if (resp == null || resp.get("access_token") == null) {
            throw new IllegalStateException("OAuth 未返回 access_token：" + resp);
        }
        accessToken = resp.get("access_token").toString();
        accessTokenExpireAt = now + TOKEN_TTL_MS;
        return accessToken;
    }
}
