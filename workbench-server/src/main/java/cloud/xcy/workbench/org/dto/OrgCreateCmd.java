package cloud.xcy.workbench.org.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public record OrgCreateCmd(
        @NotBlank @Size(max = 64) String name,
        @Size(max = 16) String kind,
        @Size(max = 255) String note) {
}
