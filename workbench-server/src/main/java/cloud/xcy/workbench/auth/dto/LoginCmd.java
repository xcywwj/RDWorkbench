package cloud.xcy.workbench.auth.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

public record LoginCmd(
        @NotBlank @Size(max = 64) String username,
        @NotBlank @Size(max = 128) String password,
        @NotBlank @Pattern(regexp = "mac|win|mobile", message = "必须是 mac/win/mobile") String clientType,
        @Size(max = 64) String deviceName) {
}
