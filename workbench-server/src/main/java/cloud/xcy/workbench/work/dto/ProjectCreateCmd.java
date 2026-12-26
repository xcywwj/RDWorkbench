package cloud.xcy.workbench.work.dto;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.LocalDate;

public record ProjectCreateCmd(
        @NotBlank @Size(max = 128) String name,
        @Size(max = 1024) String summary,
        @Size(max = 32) String status,
        @Size(max = 64) String owner,
        @Min(0) @Max(100) Integer progress,
        LocalDate startDate,
        LocalDate dueDate,
        @Size(max = 512) String risk) {
}
