package cloud.xcy.workbench.kb.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.LocalDate;

public final class TalkDtos {

    private TalkDtos() {
    }

    public record Create(
            Long memberId,
            @NotBlank @Size(max = 255) String title,
            String content,
            LocalDate talkDate) {
    }

    public record Update(
            Long memberId,
            @Size(max = 255) String title,
            String content,
            LocalDate talkDate) {
    }
}
