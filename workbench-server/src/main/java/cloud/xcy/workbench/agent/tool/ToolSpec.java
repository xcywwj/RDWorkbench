package cloud.xcy.workbench.agent.tool;

import java.util.Map;

/**
 * 工具定义：name/description 给模型看，parameters 是 JSON Schema，risk 决定是否要用户确认。
 */
public record ToolSpec(String name, String description, Map<String, Object> parameters, Risk risk) {

    public enum Risk {
        READ,
        WRITE
    }

    public Map<String, Object> toOpenAiTool() {
        return Map.of("type", "function", "function", Map.of(
                "name", name,
                "description", description,
                "parameters", parameters));
    }
}
