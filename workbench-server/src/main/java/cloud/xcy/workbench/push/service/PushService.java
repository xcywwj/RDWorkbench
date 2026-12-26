package cloud.xcy.workbench.push.service;

import cloud.xcy.workbench.push.client.HuaweiPushClient;
import cloud.xcy.workbench.push.domain.PushToken;
import cloud.xcy.workbench.push.dto.RegisterPushCmd;
import cloud.xcy.workbench.push.mapper.PushTokenMapper;
import cloud.xcy.workbench.push.vo.PushTestVO;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

import java.time.DayOfWeek;
import java.time.LocalDateTime;
import java.time.LocalTime;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.List;

@Slf4j
@Service
@RequiredArgsConstructor
public class PushService {

    private static final LocalTime QUIET_START = LocalTime.of(22, 0);
    private static final LocalTime QUIET_END = LocalTime.of(8, 0);
    private static final LocalTime WORK_START = LocalTime.of(9, 0);
    private static final LocalTime WORK_END = LocalTime.of(21, 0);

    private final PushTokenMapper tokenMapper;
    private final HuaweiPushClient pushClient;

    public void register(Long orgId, Long userId, RegisterPushCmd cmd) {
        String platform = StringUtils.hasText(cmd.platform()) ? cmd.platform() : "harmony";
        tokenMapper.upsert(orgId, userId, cmd.deviceId(), cmd.token(), platform);
    }

    public void unregister(Long userId, String deviceId) {
        tokenMapper.delete(deviceId, userId);
    }

    public int count(Long orgId, Long userId) {
        return tokenMapper.listByUser(orgId, userId).size();
    }

    public boolean workDeliveryAllowed() {
        return pushClient.workConfigured() && allowedNow(LocalDateTime.now(ZoneId.of("Asia/Shanghai")));
    }

    public boolean sendWork(long userId, long orgId, long notificationId, String title) {
        List<String> devices = tokens(orgId, userId);
        if (devices.isEmpty()) { return false; }
        String error = pushClient.sendWork(devices, orgId, notificationId, title, false);
        if (!error.isEmpty()) {
            log.warn("work notification {} push failed: {}", notificationId, error);
            return false;
        }
        log.info("work notification {} accepted by Huawei", notificationId);
        return true;
    }

    /** 用户主动触发的测试推送：不受免打扰限制。 */
    public PushTestVO test(Long orgId, Long userId) {
        List<String> tokens = tokens(orgId, userId);
        String detail = pushClient.sendWork(tokens, orgId, 0, "研发工作台 · 推送测试", true);
        return new PushTestVO(tokens.size(), detail.isEmpty(), detail);
    }

    /**
     * 主动推送统一入口：QuietHours（22:00–08:00）、工作时段（09:00–21:00）、仅工作日三道限制。
     * urgent=true 只允许测试/用户明确触发的场景绕过。
     */
    public void notifyUser(Long orgId, Long userId, String title, String body, String route, boolean urgent) {
        if (!urgent && !allowedNow(LocalDateTime.now())) {
            log.info("push skipped by policy: org={} user={} title={}", orgId, userId, title);
            return;
        }
        List<String> tokens = tokens(orgId, userId);
        if (tokens.isEmpty()) {
            return;
        }
        String err = pushClient.send(tokens, title, body, route);
        if (!err.isEmpty()) {
            log.warn("push failed: org={} user={} err={}", orgId, userId, err);
        }
    }

    static boolean allowedNow(LocalDateTime now) {
        DayOfWeek day = now.getDayOfWeek();
        if (day == DayOfWeek.SATURDAY || day == DayOfWeek.SUNDAY) {
            return false;
        }
        LocalTime t = now.toLocalTime();
        boolean quiet = !t.isBefore(QUIET_START) || t.isBefore(QUIET_END);
        boolean work = !t.isBefore(WORK_START) && t.isBefore(WORK_END);
        return work && !quiet;
    }

    private List<String> tokens(Long orgId, Long userId) {
        List<String> tokens = new ArrayList<>();
        for (PushToken token : tokenMapper.listByUser(orgId, userId)) {
            tokens.add(token.getToken());
        }
        return tokens;
    }
}
