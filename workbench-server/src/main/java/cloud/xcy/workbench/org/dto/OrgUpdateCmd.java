package cloud.xcy.workbench.org.dto;

import jakarta.validation.constraints.Size;

public record OrgUpdateCmd(
        @Size(max = 64) String name,
        @Size(max = 255) String note,
        Integer sort,
        Boolean enabled) {
}
