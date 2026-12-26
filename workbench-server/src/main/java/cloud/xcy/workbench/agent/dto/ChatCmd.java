package cloud.xcy.workbench.agent.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

/**
 * contextType/contextId：用户「此刻正在看的对象」，由客户端在跳转对话时带入。
 * 支持 mail（邮件）、task（任务）、project（项目）。
 */
public record ChatCmd(
        Long sessionId,
        @NotBlank @Size(max = 4000) String message,
        Boolean useKnowledge,
        Integer topK,
        String model,
        Long kbProjectId,
        String contextType,
        Long contextId) {
}
