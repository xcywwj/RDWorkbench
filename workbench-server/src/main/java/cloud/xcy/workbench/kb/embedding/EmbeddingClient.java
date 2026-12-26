package cloud.xcy.workbench.kb.embedding;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.client.SimpleClientHttpRequestFactory;
import org.springframework.stereotype.Component;
import org.springframework.util.StringUtils;
import org.springframework.web.client.RestClient;

import java.util.List;
import java.util.Map;

/**
 * 方舟多模态 embedding 客户端（/embeddings/multimodal，doubao-embedding-vision）。
 * 本地单机版：配置来自数据库（设置页「知识库 / 向量检索」），没有记录时回退 wb.embedding.* 环境变量。
 * 未配置或调用失败返回 null，调用方降级到关键词检索（BM25）。
 *
 * 请求：
 * {"model":"...","input":[{"type":"text","text":"..."}],"dimensions":1024}
 * 响应：
 * {"data":{"embedding":[...]}}
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class EmbeddingClient {

    private final EmbeddingConfigService configService;

    public boolean enabled() {
        return configService.resolve().enabled();
    }

    public String model() {
        return configService.resolve().model();
    }

    /**
     * 返回 null 表示当前不可用或调用失败，调用方应降级到关键词检索。
     */
    public float[] embed(String text) {
        if (!StringUtils.hasText(text)) {
            return null;
        }
        EmbeddingConfigService.Resolved cfg = configService.resolve();
        if (!cfg.enabled()) {
            return null;
        }
        try {
            // 方舟偶发慢响应时不能把聊天请求一起拖死：连接 2s、读取 5s，超时即降级为关键词检索
            SimpleClientHttpRequestFactory factory = new SimpleClientHttpRequestFactory();
            factory.setConnectTimeout(2000);
            factory.setReadTimeout(5000);
            RestClient client = RestClient.builder()
                    .requestFactory(factory)
                    .baseUrl(cfg.baseUrl())
                    .defaultHeader("Authorization", "Bearer " + cfg.apiKey())
                    .build();
            String path = StringUtils.hasText(cfg.path()) ? cfg.path() : "/embeddings/multimodal";
            Map<String, Object> body = Map.of(
                    "model", cfg.model(),
                    "input", List.of(Map.of("type", "text", "text", text)),
                    "dimensions", cfg.dimensions());
            @SuppressWarnings("unchecked")
            Map<String, Object> response = client.post()
                    .uri(path)
                    .body(body)
                    .retrieve()
                    .body(Map.class);
            if (response == null) {
                return null;
            }
            Object data = response.get("data");
            List<Number> vector = extractEmbedding(data);
            if (vector == null || vector.isEmpty()) {
                return null;
            }
            float[] result = new float[vector.size()];
            for (int i = 0; i < vector.size(); i++) {
                result[i] = vector.get(i).floatValue();
            }
            return result;
        } catch (Exception ex) {
            log.warn("embedding call failed, fallback to keyword: {}", ex.getMessage());
            return null;
        }
    }

    @SuppressWarnings("unchecked")
    private static List<Number> extractEmbedding(Object data) {
        if (data instanceof Map<?, ?> map) {
            Object embedding = map.get("embedding");
            return embedding instanceof List<?> list ? (List<Number>) list : null;
        }
        if (data instanceof List<?> list && !list.isEmpty() && list.get(0) instanceof Map<?, ?> first) {
            Object embedding = first.get("embedding");
            return embedding instanceof List<?> values ? (List<Number>) values : null;
        }
        return null;
    }
}
