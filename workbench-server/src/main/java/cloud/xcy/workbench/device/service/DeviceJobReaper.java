package cloud.xcy.workbench.device.service;

import cloud.xcy.workbench.device.domain.DeviceJob;
import cloud.xcy.workbench.device.mapper.DeviceJobMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.time.OffsetDateTime;

/**
 * 设备任务超时回收：pending 超过 60 秒没有回传，标记 timeout，避免永远挂着。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class DeviceJobReaper {

    private static final long PENDING_TIMEOUT_SECONDS = 60;

    private final DeviceJobMapper jobMapper;

    @Scheduled(fixedDelay = 30_000L)
    public void reap() {
        OffsetDateTime now = OffsetDateTime.now();
        int rows = jobMapper.update(null, Wrappers.<DeviceJob>lambdaUpdate()
                .eq(DeviceJob::getStatus, "pending")
                .lt(DeviceJob::getCreatedAt, now.minusSeconds(PENDING_TIMEOUT_SECONDS))
                .set(DeviceJob::getStatus, "timeout")
                .set(DeviceJob::getResult, "设备未在 " + PENDING_TIMEOUT_SECONDS + " 秒内回传结果")
                .set(DeviceJob::getFinishedAt, now));
        if (rows > 0) {
            log.info("device job reaper marked {} pending jobs as timeout", rows);
        }
    }
}
