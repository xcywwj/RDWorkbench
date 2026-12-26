package cloud.xcy.workbench.ai.service;

import cloud.xcy.workbench.ai.domain.AiConfig;
import cloud.xcy.workbench.ai.mapper.AiConfigMapper;
import cloud.xcy.workbench.ai.vo.AiConfigVO;
import cloud.xcy.workbench.common.support.UrlSafety;
import cloud.xcy.workbench.mail.crypto.CryptoService;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.OffsetDateTime;

/**
 * AI 配置：数据库优先，数据库没配时回退 application.yml/env。
 * Agent 运行时通过 resolve() 取配置，不再直接读配置文件。
 */
@Service
@RequiredArgsConstructor
public class AiConfigService {

    private final AiConfigMapper mapper;
    private final CryptoService crypto;

    @Value("${wb.chat.base-url:https://ark.cn-beijing.volces.com/api/v3}")
    private String defaultBaseUrl;
    @Value("${wb.chat.api-key:}")
    private String defaultApiKey;
    @Value("${wb.chat.model:}")
    private String defaultModel;

    public record Resolved(String baseUrl, String apiKey, String model, boolean enabled) {
    }

    public record Cmd(String baseUrl, String model, String apiKey, Integer enabled) {
    }

    public AiConfigVO get(Long orgId) {
        AiConfig c = find(orgId);
        if (c != null) {
            return new AiConfigVO(c.getBaseUrl(), c.getModel(),
                    StringUtils.hasText(c.getApiKeyEnc()), c.getEnabled());
        }
        return new AiConfigVO(defaultBaseUrl, defaultModel, StringUtils.hasText(defaultApiKey), 1);
    }

    @Transactional
    public AiConfigVO save(Long orgId, Cmd cmd) {
        AiConfig c = find(orgId);
        if (c == null) {
            c = new AiConfig();
            c.setOrgId(orgId);
            c.setBaseUrl(defaultBaseUrl);
            c.setModel(defaultModel);
            c.setApiKeyEnc("");
            c.setEnabled(1);
            c.setUpdatedAt(OffsetDateTime.now());
            mapper.insert(c);
        }
        if (cmd.baseUrl() != null) {
            String baseUrl = cmd.baseUrl().trim();
            UrlSafety.assertPublicHttps(baseUrl, "baseUrl");
            // 换了地址就必须重新输入 Key，避免把旧 Key 发到新域名
            if (!baseUrl.equals(c.getBaseUrl()) && !StringUtils.hasText(cmd.apiKey())) {
                throw new cloud.xcy.workbench.common.exception.BizException(
                        cloud.xcy.workbench.common.api.ErrorCode.BAD_REQUEST,
                        "修改 baseUrl 时必须同时重新填写 API Key");
            }
            c.setBaseUrl(baseUrl);
        }
        if (cmd.model() != null) c.setModel(cmd.model());
        if (StringUtils.hasText(cmd.apiKey())) c.setApiKeyEnc(crypto.encrypt(cmd.apiKey()));
        if (cmd.enabled() != null) c.setEnabled(cmd.enabled());
        c.setUpdatedAt(OffsetDateTime.now());
        mapper.updateById(c);
        return get(orgId);
    }

    public Resolved resolve(Long orgId) {
        AiConfig c = find(orgId);
        if (c != null && c.getEnabled() != null && c.getEnabled() == 1
                && StringUtils.hasText(c.getModel()) && StringUtils.hasText(c.getApiKeyEnc())) {
            return new Resolved(c.getBaseUrl(), crypto.decrypt(c.getApiKeyEnc()), c.getModel(), true);
        }
        boolean enabled = StringUtils.hasText(defaultApiKey) && StringUtils.hasText(defaultModel);
        return new Resolved(defaultBaseUrl, defaultApiKey, defaultModel, enabled);
    }

    private AiConfig find(Long orgId) {
        return mapper.selectOne(Wrappers.<AiConfig>lambdaQuery().eq(AiConfig::getOrgId, orgId));
    }
}
