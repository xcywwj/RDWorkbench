package cloud.xcy.workbench.device.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public record ExecCmd(
        @NotBlank @Size(max = 64) String tool,
        @Size(max = 4000) String arguments) {
}
