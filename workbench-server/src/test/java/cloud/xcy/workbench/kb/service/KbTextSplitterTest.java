package cloud.xcy.workbench.kb.service;

import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

class KbTextSplitterTest {

    @Test
    void blankTextReturnsEmpty() {
        assertTrue(KbTextSplitter.split(null, 100).isEmpty());
        assertTrue(KbTextSplitter.split("   ", 100).isEmpty());
    }

    @Test
    void shortParagraphsAreMerged() {
        List<String> parts = KbTextSplitter.split("第一段\n\n第二段", 100);
        assertEquals(1, parts.size());
        assertEquals("第一段\n第二段", parts.get(0));
    }

    @Test
    void longParagraphIsHardSplit() {
        String text = "a".repeat(250);
        List<String> parts = KbTextSplitter.split(text, 100);
        assertEquals(3, parts.size());
        assertEquals(100, parts.get(0).length());
        assertEquals(50, parts.get(2).length());
    }

    @Test
    void longParagraphsAreSeparated() {
        List<String> parts = KbTextSplitter.split("x".repeat(120) + "\n\n" + "y".repeat(120), 100);
        assertEquals(4, parts.size());
    }
}
