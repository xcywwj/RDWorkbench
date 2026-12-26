package cloud.xcy.workbench.ai.vo;

/** 不回传 API Key，只回是否已配置。 */
public record AiConfigVO(String baseUrl, String model, boolean hasApiKey, Integer enabled) {
}
