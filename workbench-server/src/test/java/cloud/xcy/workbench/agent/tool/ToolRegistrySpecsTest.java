package cloud.xcy.workbench.agent.tool;

import org.junit.jupiter.api.Test;

import java.util.Set;
import java.util.stream.Collectors;

import static org.junit.jupiter.api.Assertions.assertTrue;

class ToolRegistrySpecsTest {

    @Test
    void exposesMemoryAndSuggestionTools() {
        var registry = new ToolRegistry(null, null, null, null, null, null, null);
        var names = registry.specs().stream().map(ToolSpec::name).collect(Collectors.toSet());
        assertTrue(names.containsAll(Set.of("remember", "recall", "suggest_next")));
    }

    @Test
    void taskToolsCarryAssigneeAndDueDate() {
        var registry = new ToolRegistry(null, null, null, null, null, null, null);
        var create = registry.find("create_task");
        var list = registry.find("list_tasks");
        assertTrue(create != null && list != null);
        @SuppressWarnings("unchecked")
        var createProps = (java.util.Map<String, Object>) create.parameters().get("properties");
        assertTrue(createProps.keySet().containsAll(Set.of("assignee", "dueDate", "detail", "source", "projectId")));
        @SuppressWarnings("unchecked")
        var listProps = (java.util.Map<String, Object>) list.parameters().get("properties");
        assertTrue(listProps.keySet().containsAll(Set.of("assignee", "due")));
    }
}
