package cloud.xcy.workbench.work.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.LocalDate;

public final class MeetingDtos {

    private MeetingDtos() {
    }

    public record Create(
            @NotBlank @Size(max = 255) String title,
            LocalDate meetDate,
            @Size(max = 512) String attendees,
            String minutes) {
    }

    public record Update(
            @Size(max = 255) String title,
            LocalDate meetDate,
            @Size(max = 512) String attendees,
            String minutes) {
    }
}
