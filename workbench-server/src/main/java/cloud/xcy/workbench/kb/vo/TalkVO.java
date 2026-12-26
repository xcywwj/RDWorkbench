package cloud.xcy.workbench.kb.vo;

import cloud.xcy.workbench.kb.domain.Talk;

import java.time.LocalDate;
import java.time.OffsetDateTime;

public record TalkVO(Long id, Long memberId, String title, String content, LocalDate talkDate,
                     OffsetDateTime updatedAt) {

    public static TalkVO from(Talk entity) {
        return new TalkVO(entity.getId(), entity.getMemberId(), entity.getTitle(), entity.getContent(),
                entity.getTalkDate(), entity.getUpdatedAt());
    }
}
