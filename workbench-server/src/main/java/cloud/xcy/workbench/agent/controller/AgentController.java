package cloud.xcy.workbench.agent.controller;

import cloud.xcy.workbench.agent.dto.ChatCmd;
import cloud.xcy.workbench.agent.service.AgentService;
import cloud.xcy.workbench.agent.vo.ChatMessageVO;
import cloud.xcy.workbench.agent.vo.ChatSessionVO;
import cloud.xcy.workbench.agent.vo.ContextDebugVO;
import cloud.xcy.workbench.common.api.Result;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.MediaType;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

import java.util.List;

@RestController
@RequestMapping("/api/v1/agent")
@RequiredArgsConstructor
public class AgentController {

    private final AgentService agentService;

    /**
     * SSE 事件：session → delta(多次) → done；失败为 error。
     */
    @PostMapping(value = "/chat", produces = MediaType.TEXT_EVENT_STREAM_VALUE)
    public SseEmitter chat(@Valid @RequestBody ChatCmd cmd) {
        SseEmitter emitter = new SseEmitter(180_000L);
        agentService.chat(cmd, emitter);
        return emitter;
    }

    @GetMapping("/sessions")
    public Result<List<ChatSessionVO>> sessions() {
        return Result.ok(agentService.sessions());
    }

    /** 通知等系统动作共用的「系统确认」会话：有则返回，无则创建一次。 */
    @PostMapping("/sessions/system")
    public Result<ChatSessionVO> systemSession() {
        return Result.ok(agentService.systemSession());
    }

    public record RenameCmd(String title) {
    }

    @org.springframework.web.bind.annotation.DeleteMapping("/sessions/{id}")
    public Result<Void> deleteSession(@PathVariable Long id) {
        agentService.deleteSession(id);
        return Result.ok();
    }

    @org.springframework.web.bind.annotation.PatchMapping("/sessions/{id}")
    public Result<ChatSessionVO> renameSession(@PathVariable Long id, @RequestBody RenameCmd cmd) {
        return Result.ok(agentService.renameSession(id, cmd.title()));
    }

    @GetMapping("/sessions/{id}/messages")
    public Result<List<ChatMessageVO>> messages(@PathVariable Long id) {
        return Result.ok(agentService.messages(id));
    }

    /**
     * 调试：返回组装后的模型消息与检索命中，不调用模型。
     */
    @PostMapping("/context")
    public Result<ContextDebugVO> context(@Valid @RequestBody ChatCmd cmd) {
        return Result.ok(agentService.context(cmd));
    }

    public record SuggestionDecide(@jakarta.validation.constraints.NotNull Boolean accept) {
    }

    /** 采纳/忽略对话里的一条建议；忽略会写入长期记忆。 */
    @PostMapping("/suggestions/{id}/decide")
    public Result<Void> decideSuggestion(@PathVariable Long id, @Valid @RequestBody SuggestionDecide cmd) {
        agentService.decideSuggestion(id, Boolean.TRUE.equals(cmd.accept()));
        return Result.ok();
    }
}
