package cloud.xcy.workbench.work.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.LocalDate;

public final class ReportDtos {

    private ReportDtos() {
    }

    public record Create(
            Long memberId,
            @Size(max = 32) String kind,
            @NotBlank @Size(max = 255) String title,
            String content,
            LocalDate reportDate) {
    }

    public record Update(
            Long memberId,
            @Size(max = 32) String kind,
            @Size(max = 255) String title,
            String content,
            LocalDate reportDate) {
    }
}
