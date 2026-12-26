package cloud.xcy.workbench.agent.llm;

import java.util.List;

/**
 * 模型返回的一次完整响应（非流式），用于工具决策。
 */
public record Completion(String content, List<ToolCall> toolCalls, int promptTokens, int completionTokens) {

    public record ToolCall(String id, String name, String arguments) {
    }
}
