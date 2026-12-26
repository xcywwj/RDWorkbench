package cloud.xcy.workbench.agent.service;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class MemoryExtractorTest {

    @Test
    void onlyExtractsWhenUserExpressesDurablePreference() {
        assertTrue(MemoryExtractor.shouldExtract("记住：以后我的任务默认负责人是 deepseek"));
        assertTrue(MemoryExtractor.shouldExtract("以后这类邮件不要提醒我"));
        assertFalse(MemoryExtractor.shouldExtract("今天到期的任务有哪些？"));
        assertFalse(MemoryExtractor.shouldExtract("好的"));
    }
}
