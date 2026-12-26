package cloud.xcy.workbench.device.ws;

import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;

import java.time.Instant;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * 在线设备会话表（单实例内存）。多副本部署时要换成 Redis 广播。
 * 每个 deviceId 只允许一条活跃连接，且连接绑定的账号必须与设备归属一致。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class DeviceRegistry {

    private static final long STALE_SECONDS = 90;

    private final ObjectMapper objectMapper = new ObjectMapper();
    private final Map<String, WebSocketSession> sessions = new ConcurrentHashMap<>();
    private final Map<String, Long> lastSeen = new ConcurrentHashMap<>();

    /**
     * @return true 表示注册成功；false 表示该 deviceId 已被其他账号的活跃连接占用
     */
    public boolean register(String deviceId, WebSocketSession session) {
        Long requester = (Long) session.getAttributes().get("userId");
        WebSocketSession existing = sessions.get(deviceId);
        if (existing != null && existing.isOpen() && existing != session) {
            Long owner = (Long) existing.getAttributes().get("userId");
            if (owner != null && !owner.equals(requester)) {
                return false;
            }
        }
        WebSocketSession replaced = sessions.put(deviceId, session);
        lastSeen.put(deviceId, Instant.now().getEpochSecond());
        // 关闭被顶掉的旧连接必须放在 map 操作之外：close 会触发 afterConnectionClosed 回调
        if (replaced != null && replaced != session && replaced.isOpen()) {
            closeQuietly(replaced);
        }
        return true;
    }

    public void remove(String deviceId, WebSocketSession session) {
        if (sessions.remove(deviceId, session)) {
            lastSeen.remove(deviceId);
        }
    }

    /** 心跳续期。 */
    public void touch(String deviceId) {
        lastSeen.put(deviceId, Instant.now().getEpochSecond());
    }

    public boolean online(String deviceId) {
        WebSocketSession session = sessions.get(deviceId);
        return session != null && session.isOpen();
    }

    public boolean send(String deviceId, Object payload) {
        WebSocketSession session = sessions.get(deviceId);
        if (session == null || !session.isOpen()) {
            return false;
        }
        try {
            synchronized (session) {
                session.sendMessage(new TextMessage(objectMapper.writeValueAsString(payload)));
            }
            return true;
        } catch (Exception ex) {
            log.warn("send to device {} failed: {}", deviceId, ex.getMessage());
            return false;
        }
    }

    public Map<String, WebSocketSession> all() {
        return sessions;
    }

    /**
     * 清理半开连接：超过 90 秒没有任何心跳/消息就主动关闭，避免设备永远显示在线。
     */
    @Scheduled(fixedDelay = 60_000L)
    public void reapStale() {
        long deadline = Instant.now().getEpochSecond() - STALE_SECONDS;
        sessions.forEach((deviceId, session) -> {
            Long seen = lastSeen.get(deviceId);
            if (seen == null) {
                lastSeen.put(deviceId, Instant.now().getEpochSecond());
                return;
            }
            if (seen < deadline) {
                log.info("closing stale device session: {}", deviceId);
                closeQuietly(session);
                sessions.remove(deviceId, session);
                lastSeen.remove(deviceId);
            }
        });
    }

    private static void closeQuietly(WebSocketSession session) {
        if (session == null) {
            return;
        }
        try {
            session.close(CloseStatus.NORMAL);
        } catch (Exception ignored) {
            // 连接可能已经断开
        }
    }
}
