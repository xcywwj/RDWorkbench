package cloud.xcy.workbench.work.vo;

import cloud.xcy.workbench.work.domain.WorkEvent;

import java.time.OffsetDateTime;

public record EventVO(Long id, String title, OffsetDateTime startAt, OffsetDateTime endAt, String type, String note,
                      OffsetDateTime updatedAt) {

    public static EventVO from(WorkEvent entity) {
        return new EventVO(entity.getId(), entity.getTitle(), entity.getStartAt(), entity.getEndAt(),
                entity.getType(), entity.getNote(), entity.getUpdatedAt());
    }
}
