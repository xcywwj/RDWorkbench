package cloud.xcy.workbench.work.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.OffsetDateTime;

public final class EventDtos {

    private EventDtos() {
    }

    public record Create(
            @NotBlank @Size(max = 255) String title,
            OffsetDateTime startAt,
            OffsetDateTime endAt,
            @Size(max = 24) String type,
            @Size(max = 1024) String note) {
    }

    public record Update(
            @Size(max = 255) String title,
            OffsetDateTime startAt,
            OffsetDateTime endAt,
            @Size(max = 24) String type,
            @Size(max = 1024) String note) {
    }
}
