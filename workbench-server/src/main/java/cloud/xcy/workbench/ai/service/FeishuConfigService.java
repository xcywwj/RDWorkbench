package cloud.xcy.workbench.ai.service;

import cloud.xcy.workbench.ai.domain.FeishuConfig;
import cloud.xcy.workbench.ai.mapper.FeishuConfigMapper;
import cloud.xcy.workbench.mail.crypto.CryptoService;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.OffsetDateTime;

@Service
@RequiredArgsConstructor
public class FeishuConfigService {

    private final FeishuConfigMapper mapper;
    private final CryptoService crypto;

    public record VO(String appId, boolean hasAppSecret, String chatMap, Integer enabled) {
    }

    public record Cmd(String appId, String appSecret, String chatMap, Integer enabled) {
    }

    public record Resolved(String appId, String appSecret, String chatMap, boolean enabled) {
    }

    public VO get(Long orgId) {
        FeishuConfig c = find(orgId);
        if (c == null) return new VO("", false, "", 0);
        return new VO(c.getAppId(), StringUtils.hasText(c.getAppSecretEnc()), c.getChatMap(), c.getEnabled());
    }

    @Transactional
    public VO save(Long orgId, Cmd cmd) {
        FeishuConfig c = find(orgId);
        if (c == null) {
            c = new FeishuConfig();
            c.setOrgId(orgId);
            c.setAppId("");
            c.setAppSecretEnc("");
            c.setChatMap("");
            c.setEnabled(0);
            c.setUpdatedAt(OffsetDateTime.now());
            mapper.insert(c);
        }
        if (cmd.appId() != null) c.setAppId(cmd.appId());
        if (StringUtils.hasText(cmd.appSecret())) c.setAppSecretEnc(crypto.encrypt(cmd.appSecret()));
        if (cmd.chatMap() != null) c.setChatMap(cmd.chatMap());
        if (cmd.enabled() != null) c.setEnabled(cmd.enabled());
        c.setUpdatedAt(OffsetDateTime.now());
        mapper.updateById(c);
        return get(orgId);
    }

    public Resolved resolve(Long orgId) {
        FeishuConfig c = find(orgId);
        if (c == null) return new Resolved("", "", "", false);
        return new Resolved(c.getAppId(), crypto.decrypt(c.getAppSecretEnc()), c.getChatMap(),
                c.getEnabled() != null && c.getEnabled() == 1);
    }

    private FeishuConfig find(Long orgId) {
        return mapper.selectOne(Wrappers.<FeishuConfig>lambdaQuery().eq(FeishuConfig::getOrgId, orgId));
    }
}
