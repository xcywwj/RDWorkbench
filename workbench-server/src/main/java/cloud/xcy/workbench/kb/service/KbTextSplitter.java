package cloud.xcy.workbench.kb.service;

import java.util.ArrayList;
import java.util.List;

/**
 * 轻量切片：按空行分段，超长段按长度硬切。中文按字符计，不依赖 tokenizer。
 */
public final class KbTextSplitter {

    private KbTextSplitter() {
    }

    public static List<String> split(String text, int maxLength) {
        List<String> chunks = new ArrayList<>();
        if (text == null || text.isBlank()) {
            return chunks;
        }
        int limit = Math.max(maxLength, 100);
        StringBuilder buffer = new StringBuilder();
        for (String paragraph : text.split("\\n\\s*\\n")) {
            String part = paragraph.strip();
            if (part.isEmpty()) {
                continue;
            }
            if (part.length() > limit) {
                if (buffer.length() > 0) {
                    chunks.add(buffer.toString());
                    buffer.setLength(0);
                }
                chunks.addAll(hardSplit(part, limit));
                continue;
            }
            if (buffer.length() + part.length() + 1 > limit && buffer.length() > 0) {
                chunks.add(buffer.toString());
                buffer.setLength(0);
            }
            if (buffer.length() > 0) {
                buffer.append('\n');
            }
            buffer.append(part);
        }
        if (buffer.length() > 0) {
            chunks.add(buffer.toString());
        }
        return chunks;
    }

    private static List<String> hardSplit(String text, int limit) {
        List<String> parts = new ArrayList<>();
        int start = 0;
        while (start < text.length()) {
            int end = Math.min(start + limit, text.length());
            parts.add(text.substring(start, end));
            start = end;
        }
        return parts;
    }
}
