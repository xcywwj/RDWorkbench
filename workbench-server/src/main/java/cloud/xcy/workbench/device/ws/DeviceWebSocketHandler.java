package cloud.xcy.workbench.device.ws;

import cloud.xcy.workbench.device.domain.Device;
import cloud.xcy.workbench.device.service.DeviceService;
import cn.dev33.satoken.stp.StpUtil;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;
import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;
import org.springframework.web.socket.handler.TextWebSocketHandler;

import java.net.URI;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.Map;

/**
 * 设备执行器通道。协议：
 * 客户端 → register {deviceId,name,clientType,capabilities}
 * 服务端 → tool.invoke {jobId,tool,arguments}
 * 客户端 → tool.result {jobId,ok,output}
 * 客户端 → heartbeat
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class DeviceWebSocketHandler extends TextWebSocketHandler {

    private final DeviceRegistry registry;
    private final DeviceService deviceService;
    private final ObjectMapper objectMapper = new ObjectMapper();

    @Override
    public void afterConnectionEstablished(WebSocketSession session) throws Exception {
        String token = queryParam(session.getUri(), "token");
        Object loginId = null;
        try {
            if (token != null) {
                loginId = StpUtil.getLoginIdByToken(token);
            }
        } catch (Exception ignored) {
            // 无效 token
        }
        if (loginId == null) {
            session.close(CloseStatus.NOT_ACCEPTABLE.withReason("invalid token"));
            return;
        }
        session.getAttributes().put("userId", Long.valueOf(loginId.toString()));
    }

    @Override
    protected void handleTextMessage(WebSocketSession session, TextMessage message) {
        Long userId = (Long) session.getAttributes().get("userId");
        if (userId == null) {
            return;
        }
        try {
            JsonNode node = objectMapper.readTree(message.getPayload());
            String type = node.path("type").asText("");
            switch (type) {
                case "register" -> {
                    String deviceId = node.path("deviceId").asText("");
                    if (deviceId.isBlank()) {
                        return;
                    }
                    Device device;
                    try {
                        device = deviceService.register(userId, deviceId,
                                node.path("name").asText(""),
                                node.path("clientType").asText("mac"),
                                node.path("capabilities").toString());
                    } catch (Exception denied) {
                        send(session, Map.of("type", "error", "message", "设备注册被拒绝"));
                        session.close(CloseStatus.POLICY_VIOLATION.withReason("device occupied"));
                        return;
                    }
                    if (!registry.register(deviceId, session)) {
                        send(session, Map.of("type", "error", "message", "设备连接已被占用"));
                        session.close(CloseStatus.POLICY_VIOLATION.withReason("device occupied"));
                        return;
                    }
                    session.getAttributes().put("deviceId", deviceId);
                    session.getAttributes().put("orgId", device.getOrgId());
                    send(session, Map.of("type", "registered", "deviceId", deviceId));
                }
                case "tool.result" -> {
                    Object registered = session.getAttributes().get("deviceId");
                    if (registered == null) {
                        // 未注册的连接不允许写任务结果
                        return;
                    }
                    deviceService.completeJob(
                            node.path("jobId").asLong(0),
                            registered.toString(),
                            node.path("ok").asBoolean(false),
                            node.path("output").asText(""));
                }
                case "heartbeat" -> {
                    Object deviceId = session.getAttributes().get("deviceId");
                    if (deviceId != null) {
                        registry.touch(deviceId.toString());
                        deviceService.touch(deviceId.toString());
                    }
                }
                default -> log.debug("unknown device message type: {}", type);
            }
        } catch (Exception ex) {
            log.warn("device message failed: {}", ex.getMessage());
        }
    }

    @Override
    public void afterConnectionClosed(WebSocketSession session, CloseStatus status) {
        Object deviceId = session.getAttributes().get("deviceId");
        if (deviceId != null) {
            registry.remove(deviceId.toString(), session);
            deviceService.markOffline(deviceId.toString());
        }
    }

    private void send(WebSocketSession session, Object payload) {
        try {
            synchronized (session) {
                session.sendMessage(new TextMessage(objectMapper.writeValueAsString(payload)));
            }
        } catch (Exception ignored) {
            // 连接可能已断开
        }
    }

    private static String queryParam(URI uri, String name) {
        if (uri == null || uri.getQuery() == null) {
            return null;
        }
        for (String part : uri.getQuery().split("&")) {
            int eq = part.indexOf('=');
            if (eq > 0 && part.substring(0, eq).equals(name)) {
                return URLDecoder.decode(part.substring(eq + 1), StandardCharsets.UTF_8);
            }
        }
        return null;
    }
}
