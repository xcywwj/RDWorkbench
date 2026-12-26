package cloud.xcy.workbench.kb.dto;

import jakarta.validation.constraints.NotBlank;

public record SearchCmd(
        @NotBlank String query,
        Integer topK,
        Long projectId) {
}
