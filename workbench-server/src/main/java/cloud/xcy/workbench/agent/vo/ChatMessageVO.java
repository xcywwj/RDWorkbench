package cloud.xcy.workbench.agent.vo;

import cloud.xcy.workbench.agent.domain.AgentConfirmation;
import cloud.xcy.workbench.agent.domain.ChatMessage;

import java.time.OffsetDateTime;

public record ChatMessageVO(Long id, String role, String content, OffsetDateTime createdAt,
                            Long confirmId, String confirmTool, String confirmArgs) {

    public static ChatMessageVO from(ChatMessage message) {
        return new ChatMessageVO(message.getId(), message.getRole(), message.getContent(),
                message.getCreatedAt(), null, null, null);
    }

    public static ChatMessageVO withConfirm(ChatMessage message, AgentConfirmation confirmation) {
        return new ChatMessageVO(message.getId(), message.getRole(), message.getContent(),
                message.getCreatedAt(), confirmation.getId(), confirmation.getToolName(),
                confirmation.getArguments());
    }
}
