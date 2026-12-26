package cloud.xcy.workbench.agent.llm;

import com.fasterxml.jackson.databind.ObjectMapper;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 兼容层：模型偶尔把工具调用写成 DSML 标记文本（<｜｜DSML｜｜ invoke name="x">…），
 * 而不是结构化 tool_calls。解析失败返回空列表，调用方会当作普通回答处理。
 */
final class DsmlToolCalls {

    private DsmlToolCalls() {
    }

    private static final java.util.regex.Pattern DSML_INVOKE = java.util.regex.Pattern.compile(
            "invoke\\s+name=\"([^\"]+)\"[^>]*>(.*?)</[^>]*invoke>", java.util.regex.Pattern.DOTALL);
    private static final java.util.regex.Pattern DSML_PARAM = java.util.regex.Pattern.compile(
            "parameter\\s+name=\"([^\"]+)\"[^>]*>(.*?)</[^>]*parameter>", java.util.regex.Pattern.DOTALL);

    /** 从 model content 里解析 DSML 形式的工具调用（<｜｜DSML｜｜ invoke name="x">…）。 */
    static List<Completion.ToolCall> parse(String content, ObjectMapper mapper) {
        List<Completion.ToolCall> out = new java.util.ArrayList<>();
        try {
            var mi = DSML_INVOKE.matcher(content);
            int idx = 0;
            while (mi.find()) {
                String name = mi.group(1).trim();
                if (name.isEmpty()) {
                    continue;
                }
                Map<String, Object> args = new java.util.LinkedHashMap<>();
                var mp = DSML_PARAM.matcher(mi.group(2));
                while (mp.find()) {
                    String key = mp.group(1).trim();
                    String raw = mp.group(2).trim()
                            .replace("&quot;", "\"")
                            .replace("&amp;", "&")
                            .replace("&lt;", "<")
                            .replace("&gt;", ">");
                    Object value = raw;
                    if (raw.startsWith("{") || raw.startsWith("[") || raw.startsWith("\"")) {
                        try {
                            value = mapper.readTree(raw);
                        } catch (Exception ignored) {
                            // 不是 JSON 就按字符串参数处理
                        }
                    } else if (raw.matches("-?\\d+")) {
                        try {
                            value = Long.parseLong(raw);
                        } catch (NumberFormatException ignored) {
                            // 超出 long 范围就按字符串
                        }
                    }
                    args.put(key, value);
                }
                out.add(new Completion.ToolCall("dsml-" + (++idx), name, mapper.writeValueAsString(args)));
            }
        } catch (Exception ex) {
            return List.of();
        }
        return out;
    }

}
