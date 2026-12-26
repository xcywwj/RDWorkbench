package cloud.xcy.workbench.agent.vo;

import cloud.xcy.workbench.agent.domain.ChatSession;

import java.time.OffsetDateTime;

public record ChatSessionVO(Long id, String title, OffsetDateTime updatedAt, boolean compacted) {

    public static ChatSessionVO from(ChatSession session) {
        boolean compacted = session.getSummary() != null && !session.getSummary().isBlank();
        return new ChatSessionVO(session.getId(), session.getTitle(), session.getUpdatedAt(), compacted);
    }
}
