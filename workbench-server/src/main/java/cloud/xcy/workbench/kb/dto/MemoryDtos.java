package cloud.xcy.workbench.kb.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public final class MemoryDtos {

    private MemoryDtos() {
    }

    public record Create(
            @Size(max = 32) String kind,
            @NotBlank String content,
            @Size(max = 64) String source) {
    }

    public record Update(
            @Size(max = 32) String kind,
            String content,
            @Size(max = 64) String source) {
    }
}
