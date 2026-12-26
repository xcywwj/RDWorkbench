package cloud.xcy.workbench.auth.service;

import org.springframework.stereotype.Component;

import java.time.Duration;
import java.util.concurrent.ConcurrentHashMap;

/**
 * 单机版的登录失败计数（替代在线版的 Redis）。
 * 本地版只有一个 JVM 进程，进程内计数就够了；app 只监听 127.0.0.1，重启清零不影响安全。
 */
@Component
public class LoginAttemptGuard {

    private record Entry(int count, long expiresAt) {
    }

    private final ConcurrentHashMap<String, Entry> attempts = new ConcurrentHashMap<>();

    public boolean isLocked(String key, int max) {
        Entry e = attempts.get(key);
        if (e == null) {
            return false;
        }
        if (System.currentTimeMillis() >= e.expiresAt()) {
            attempts.remove(key, e);
            return false;
        }
        return e.count() >= max;
    }

    public void increaseFail(String key, Duration window) {
        long now = System.currentTimeMillis();
        attempts.compute(key, (k, old) -> {
            if (old == null || old.expiresAt() <= now) {
                return new Entry(1, now + window.toMillis());
            }
            return new Entry(old.count() + 1, old.expiresAt());
        });
    }

    public void clear(String key) {
        attempts.remove(key);
    }
}
