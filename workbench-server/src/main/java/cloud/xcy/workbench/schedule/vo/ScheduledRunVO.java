package cloud.xcy.workbench.schedule.vo;

import cloud.xcy.workbench.schedule.domain.ScheduledRun;

import java.time.OffsetDateTime;

public record ScheduledRunVO(Long id, Long jobId, String status, String message,
                             OffsetDateTime startedAt, OffsetDateTime finishedAt) {

    public static ScheduledRunVO from(ScheduledRun r) {
        return new ScheduledRunVO(r.getId(), r.getJobId(), r.getStatus(), r.getMessage(),
                r.getStartedAt(), r.getFinishedAt());
    }
}
