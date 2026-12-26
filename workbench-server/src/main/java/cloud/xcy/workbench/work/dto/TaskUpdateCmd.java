package cloud.xcy.workbench.work.dto;

import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

import java.time.LocalDate;

public record TaskUpdateCmd(
        @Size(max = 255) String title,
        String detail,
        @Size(max = 64) String assignee,
        @Size(max = 32) String status,
        @Size(max = 16) String priority,
        Long projectId,
        LocalDate dueDate,
        Integer sort,
        @NotNull Long version) {
}
