package cloud.xcy.workbench.agent.dto;

import jakarta.validation.constraints.NotNull;

public record ConfirmCmd(@NotNull Boolean approve) {
}
