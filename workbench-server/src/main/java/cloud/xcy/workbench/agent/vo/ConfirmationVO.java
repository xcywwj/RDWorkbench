package cloud.xcy.workbench.agent.vo;

import cloud.xcy.workbench.agent.domain.AgentConfirmation;

import java.time.OffsetDateTime;

public record ConfirmationVO(Long id, Long sessionId, String toolName, String arguments, String status,
                             String result, OffsetDateTime createdAt, String resultRef, Long resultId) {

    public static ConfirmationVO from(AgentConfirmation entity) {
        return new ConfirmationVO(entity.getId(), entity.getSessionId(), entity.getToolName(),
                entity.getArguments(), entity.getStatus(), entity.getResult(), entity.getCreatedAt(),
                entity.getResultRef() == null ? "" : entity.getResultRef(),
                entity.getResultId() == null ? 0L : entity.getResultId());
    }
}
