package cloud.xcy.workbench.schedule.vo;

import cloud.xcy.workbench.schedule.domain.ScheduledJob;

import java.time.OffsetDateTime;

public record ScheduledJobVO(Long id, String name, String handler, String cronExpr, Integer enabled,
                             OffsetDateTime lastRunAt, String lastStatus, String lastError) {

    public static ScheduledJobVO from(ScheduledJob j) {
        return new ScheduledJobVO(j.getId(), j.getName(), j.getHandler(), j.getCronExpr(), j.getEnabled(),
                j.getLastRunAt(), j.getLastStatus(), j.getLastError());
    }
}
