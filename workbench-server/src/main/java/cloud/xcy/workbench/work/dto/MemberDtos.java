package cloud.xcy.workbench.work.dto;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public final class MemberDtos {

    private MemberDtos() {
    }

    public record Create(
            @NotBlank @Size(max = 64) String name,
            @Size(max = 64) String role,
            @Email @Size(max = 128) String email,
            @Size(max = 32) String status,
            @Min(0) Integer load,
            @Size(max = 512) String note) {
    }

    public record Update(
            @Size(max = 64) String name,
            @Size(max = 64) String role,
            @Email @Size(max = 128) String email,
            @Size(max = 32) String status,
            @Min(0) Integer load,
            @Size(max = 512) String note) {
    }
}
