package cloud.xcy.workbench.agent.llm;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

class DsmlToolCallsTest {

    @Test
    void parsesInvokeAndTypedParameters() throws Exception {
        String content = "  <｜｜DSML｜｜ calls> <｜｜DSML｜｜ invoke name=\"search_knowledge\"> "
                + "<｜｜DSML｜｜ parameter name=\"query\" string=\"true\">S2 阶段 收尾</｜｜DSML｜｜ parameter> "
                + "<｜｜DSML｜｜ parameter name=\"topK\" string=\"false\">3</｜｜DSML｜｜ parameter> "
                + "</｜｜DSML｜｜ invoke> </｜｜DSML｜｜ calls>";
        var calls = DsmlToolCalls.parse(content, new ObjectMapper());
        assertEquals(1, calls.size());
        assertEquals("search_knowledge", calls.get(0).name());
        var args = new ObjectMapper().readTree(calls.get(0).arguments());
        assertEquals("S2 阶段 收尾", args.path("query").asText());
        assertEquals(3, args.path("topK").asInt());
    }

    @Test
    void returnsEmptyWhenNoDsmlInvoke() {
        assertTrue(DsmlToolCalls.parse("普通回答，没有工具调用", new ObjectMapper()).isEmpty());
    }
}
