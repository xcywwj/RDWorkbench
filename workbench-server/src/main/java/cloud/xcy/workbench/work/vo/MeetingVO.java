package cloud.xcy.workbench.work.vo;

import cloud.xcy.workbench.work.domain.Meeting;

import java.time.LocalDate;
import java.time.OffsetDateTime;

public record MeetingVO(Long id, String title, LocalDate meetDate, String attendees, String minutes,
                        OffsetDateTime updatedAt) {

    public static MeetingVO from(Meeting entity) {
        return new MeetingVO(entity.getId(), entity.getTitle(), entity.getMeetDate(), entity.getAttendees(),
                entity.getMinutes(), entity.getUpdatedAt());
    }
}
