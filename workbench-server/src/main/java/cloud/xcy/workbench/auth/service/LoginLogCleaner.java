package cloud.xcy.workbench.auth.service;

import cloud.xcy.workbench.auth.domain.SysLoginLog;
import cloud.xcy.workbench.auth.mapper.SysLoginLogMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.time.OffsetDateTime;

/**
 * 登录日志保留 180 天：失败登录会持续写入，长期不清理会让表无限增长。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class LoginLogCleaner {

    private static final int KEEP_DAYS = 180;

    private final SysLoginLogMapper loginLogMapper;

    @Scheduled(cron = "0 40 3 * * *")
    public void clean() {
        try {
            int rows = loginLogMapper.delete(Wrappers.<SysLoginLog>lambdaQuery()
                    .lt(SysLoginLog::getCreatedAt, OffsetDateTime.now().minusDays(KEEP_DAYS)));
            if (rows > 0) {
                log.info("login log cleanup removed {} rows older than {} days", rows, KEEP_DAYS);
            }
        } catch (Exception ex) {
            log.warn("login log cleanup failed: {}", ex.getMessage());
        }
    }
}
