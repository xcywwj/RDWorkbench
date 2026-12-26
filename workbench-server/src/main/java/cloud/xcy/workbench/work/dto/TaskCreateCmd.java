package cloud.xcy.workbench.work.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.LocalDate;

public record TaskCreateCmd(
        @NotBlank @Size(max = 255) String title,
        Long projectId,
        String detail,
        @Size(max = 64) String assignee,
        @Size(max = 32) String status,
        @Size(max = 16) String priority,
        LocalDate dueDate,
        Integer sort) {
}
