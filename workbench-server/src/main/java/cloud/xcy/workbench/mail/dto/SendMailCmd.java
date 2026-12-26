package cloud.xcy.workbench.mail.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

public record SendMailCmd(
        @NotNull Long accountId,
        @NotBlank @Size(max = 2000) String to,
        @Size(max = 2000) String cc,
        @Size(max = 500) String subject,
        @Size(max = 1_000_000) String body,
        @Size(max = 1_000_000) String htmlBody) {
}
