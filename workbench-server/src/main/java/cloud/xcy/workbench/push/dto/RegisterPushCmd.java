package cloud.xcy.workbench.push.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public record RegisterPushCmd(
        @NotBlank @Size(max = 64) String deviceId,
        @NotBlank @Size(max = 512) String token,
        @Size(max = 16) String platform) {
}
