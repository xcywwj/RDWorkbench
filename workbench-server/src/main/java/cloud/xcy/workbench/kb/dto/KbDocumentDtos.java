package cloud.xcy.workbench.kb.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public final class KbDocumentDtos {

    private KbDocumentDtos() {
    }

    public record Create(
            @NotBlank @Size(max = 255) String title,
            @Size(max = 32) String kind,
            @Size(max = 512) String tags,
            String content,
            @Size(max = 32) String sourceType,
            Long sourceId,
            Long projectId) {
    }

    public record Update(
            @Size(max = 255) String title,
            @Size(max = 32) String kind,
            @Size(max = 512) String tags,
            String content,
            Long projectId) {
    }
}
