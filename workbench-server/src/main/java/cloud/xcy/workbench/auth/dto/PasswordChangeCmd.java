package cloud.xcy.workbench.auth.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

public record PasswordChangeCmd(
        @NotBlank @Size(max = 128) String oldPassword,
        @NotBlank @Size(min = 8, max = 128)
        @Pattern(regexp = "^(?=.*[A-Za-z])(?=.*\\d).+$", message = "至少包含字母和数字")
        String newPassword) {
}
