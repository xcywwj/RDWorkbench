package cloud.xcy.workbench.schedule.service;

import cloud.xcy.workbench.kb.service.KbSyncService;
import cloud.xcy.workbench.schedule.domain.ScheduledJob;
import cloud.xcy.workbench.schedule.domain.ScheduledRun;
import cloud.xcy.workbench.schedule.mapper.ScheduledJobMapper;
import cloud.xcy.workbench.schedule.mapper.ScheduledRunMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.scheduling.support.CronExpression;
import org.springframework.stereotype.Component;

import java.time.Duration;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.time.ZonedDateTime;

/**
 * 定时任务执行器：每 30 秒扫描一次启用的任务，按 cron 判断是否到期。
 * 单机部署用 Spring 调度即可；多实例/需要可视化调度时再考虑 xxl-job。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class JobRunner {

    private final ScheduledJobMapper jobMapper;
    private final ScheduledRunMapper runMapper;
    private final KbSyncService kbSyncService;

    @Scheduled(fixedDelay = 30_000L)
    public void tick() {
        for (ScheduledJob job : jobMapper.selectList(Wrappers.<ScheduledJob>lambdaQuery()
                .eq(ScheduledJob::getEnabled, 1))) {
            if (due(job)) {
                run(job, "auto");
            }
        }
    }

    public void run(ScheduledJob job, String trigger) {
        ScheduledRun run = new ScheduledRun();
        run.setJobId(job.getId());
        run.setOrgId(job.getOrgId());
        run.setStatus("running");
        run.setMessage(trigger);
        run.setStartedAt(OffsetDateTime.now());
        runMapper.insert(run);

        try {
            switch (job.getHandler()) {
                case "kb.sync" -> kbSyncService.sync(job.getOrgId());
                default -> throw new IllegalArgumentException("未知 handler: " + job.getHandler());
            }
            run.setStatus("ok");
            job.setLastStatus("ok");
            job.setLastError("");
        } catch (Exception ex) {
            run.setStatus("error");
            run.setMessage(trigger + " · " + ex.getMessage());
            job.setLastStatus("error");
            job.setLastError(ex.getMessage() == null ? "unknown" : ex.getMessage().substring(0, Math.min(500, ex.getMessage().length())));
            log.warn("scheduled job {} failed: {}", job.getId(), ex.getMessage());
        }
        run.setFinishedAt(OffsetDateTime.now());
        runMapper.updateById(run);

        job.setLastRunAt(OffsetDateTime.now());
        job.setUpdatedAt(OffsetDateTime.now());
        jobMapper.updateById(job);
    }

    /**
     * 到期判断。必须在同一时区里算：之前用 LocalDateTime + atZone，
     * 数据库读回的时间与本地时区不一致时会把「下一次触发」算到过去，
     * 结果每 30 秒都判为到期（历史 1.8 万条 kb.sync 记录就是这么来的）。
     */
    private boolean due(ScheduledJob job) {
        try {
            CronExpression cron = CronExpression.parse(job.getCronExpr());
            ZonedDateTime now = ZonedDateTime.now();
            ZonedDateTime base = job.getLastRunAt() == null
                    ? now.minusMinutes(5)
                    : job.getLastRunAt().atZoneSameInstant(now.getZone());
            ZonedDateTime next = cron.next(base);
            if (next == null) {
                return false;
            }
            // 再加一道保险：同一任务 20 秒内不重复触发
            if (job.getLastRunAt() != null
                    && Duration.between(job.getLastRunAt(), OffsetDateTime.now()).getSeconds() < 20) {
                return false;
            }
            return !now.isBefore(next);
        } catch (Exception ex) {
            log.warn("job {} bad cron {}: {}", job.getId(), job.getCronExpr(), ex.getMessage());
            return false;
        }
    }

    /** 运行记录只保留 30 天，避免无限增长。 */
    @Scheduled(cron = "0 40 4 * * *")
    public void pruneRuns() {
        try {
            int rows = runMapper.delete(Wrappers.<ScheduledRun>lambdaQuery()
                    .lt(ScheduledRun::getStartedAt, OffsetDateTime.now().minusDays(30)));
            if (rows > 0) {
                log.info("scheduled_run cleanup removed {} rows", rows);
            }
        } catch (Exception ex) {
            log.warn("scheduled_run cleanup failed: {}", ex.getMessage());
        }
    }
}
