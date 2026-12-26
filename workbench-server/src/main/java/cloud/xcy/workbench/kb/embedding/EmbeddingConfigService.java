package cloud.xcy.workbench.kb.embedding;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.support.UrlSafety;
import cloud.xcy.workbench.kb.domain.EmbeddingConfig;
import cloud.xcy.workbench.kb.domain.KbChunk;
import cloud.xcy.workbench.kb.mapper.EmbeddingConfigMapper;
import cloud.xcy.workbench.kb.mapper.KbChunkMapper;
import cloud.xcy.workbench.mail.crypto.CryptoService;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.OffsetDateTime;

/**
 * 本地单机版的 embedding 配置（设置页「知识库 / 向量检索」）。
 * 数据库有记录时以数据库为准；没有记录时回退 application.yml / 环境变量（wb.embedding.*）。
 * 单机版只有一个空间，所有记录按 org_id=1 存一份。
 */
@Service
@RequiredArgsConstructor
public class EmbeddingConfigService {

    private final EmbeddingConfigMapper mapper;
    private final KbChunkMapper chunkMapper;
    private final CryptoService crypto;

    @Value("${wb.embedding.enabled:false}")
    private boolean envEnabled;
    @Value("${wb.embedding.base-url:}")
    private String envBaseUrl;
    @Value("${wb.embedding.api-key:}")
    private String envApiKey;
    @Value("${wb.embedding.model:doubao-embedding-vision-251215}")
    private String envModel;
    @Value("${wb.embedding.path:/embeddings/multimodal}")
    private String envPath;
    @Value("${wb.embedding.dimensions:1024}")
    private int envDimensions;

    public record View(boolean enabled, String baseUrl, String model, int dimensions, String path,
                       boolean hasApiKey, boolean ready, long chunks, long embedded) {
    }

    public record Cmd(Boolean enabled, String baseUrl, String model, Integer dimensions, String path,
                      String apiKey) {
    }

    public record Resolved(String baseUrl, String apiKey, String model, int dimensions, String path,
                           boolean enabled) {
    }

    private EmbeddingConfig find() {
        return mapper.selectOne(Wrappers.<EmbeddingConfig>lambdaQuery()
                .eq(EmbeddingConfig::getOrgId, 1L).last("limit 1"));
    }

    public View view() {
        EmbeddingConfig c = find();
        long chunks = nz(chunkMapper.selectCount(null));
        long embedded = nz(chunkMapper.selectCount(
                Wrappers.<KbChunk>lambdaQuery().isNotNull(KbChunk::getEmbedding)));
        if (c != null) {
            boolean on = c.getEnabled() != null && c.getEnabled() == 1;
            boolean hasKey = StringUtils.hasText(c.getApiKeyEnc());
            int dims = c.getDimensions() == null ? 1024 : c.getDimensions();
            boolean ready = on && hasKey && StringUtils.hasText(c.getBaseUrl())
                    && StringUtils.hasText(c.getModel()) && dims > 0;
            return new View(on, str(c.getBaseUrl()), str(c.getModel()), dims, str(c.getPath()),
                    hasKey, ready, chunks, embedded);
        }
        boolean hasKey = StringUtils.hasText(envApiKey);
        boolean ready = envEnabled && hasKey && StringUtils.hasText(envBaseUrl)
                && StringUtils.hasText(envModel);
        return new View(envEnabled, str(envBaseUrl), str(envModel), envDimensions, str(envPath),
                hasKey, ready, chunks, embedded);
    }

    @Transactional
    public View save(Cmd cmd) {
        EmbeddingConfig c = find();
        boolean created = false;
        if (c == null) {
            c = new EmbeddingConfig();
            c.setOrgId(1L);
            c.setBaseUrl(str(envBaseUrl));
            c.setModel(str(envModel));
            c.setApiKeyEnc("");
            c.setPath(StringUtils.hasText(envPath) ? envPath : "/embeddings/multimodal");
            c.setDimensions(envDimensions);
            c.setEnabled(0);
            created = true;
        }
        if (cmd.baseUrl() != null) {
            String baseUrl = cmd.baseUrl().trim();
            if (!baseUrl.equals(str(c.getBaseUrl())) && !StringUtils.hasText(cmd.apiKey())) {
                throw new BizException(ErrorCode.BAD_REQUEST, "修改服务地址时必须同时重新填写 API Key");
            }
            if (StringUtils.hasText(baseUrl)) {
                UrlSafety.assertPublicHttps(baseUrl, "baseUrl");
            }
            c.setBaseUrl(baseUrl);
        }
        if (cmd.model() != null) {
            c.setModel(cmd.model().trim());
        }
        if (cmd.path() != null && StringUtils.hasText(cmd.path())) {
            c.setPath(cmd.path().trim());
        }
        if (cmd.dimensions() != null) {
            c.setDimensions(Math.min(Math.max(cmd.dimensions(), 1), 4096));
        }
        if (StringUtils.hasText(cmd.apiKey())) {
            c.setApiKeyEnc(crypto.encrypt(cmd.apiKey().trim()));
        }
        if (cmd.enabled() != null) {
            c.setEnabled(cmd.enabled() ? 1 : 0);
        } else if (created) {
            c.setEnabled(1);
        }
        c.setUpdatedAt(OffsetDateTime.now());
        if (created) {
            mapper.insert(c);
        } else {
            mapper.updateById(c);
        }
        return view();
    }

    /** 当前生效的 embedding 配置（enabled=false 表示调用方应降级关键词检索）。 */
    public Resolved resolve() {
        EmbeddingConfig c = find();
        if (c != null) {
            boolean on = c.getEnabled() != null && c.getEnabled() == 1;
            boolean ready = on && StringUtils.hasText(c.getBaseUrl())
                    && StringUtils.hasText(c.getModel()) && StringUtils.hasText(c.getApiKeyEnc());
            int dims = c.getDimensions() == null ? 1024 : c.getDimensions();
            if (!ready) {
                return new Resolved(str(c.getBaseUrl()), null, str(c.getModel()), dims,
                        str(c.getPath()), false);
            }
            return new Resolved(c.getBaseUrl(), crypto.decrypt(c.getApiKeyEnc()), c.getModel(), dims,
                    c.getPath(), true);
        }
        boolean on = envEnabled && StringUtils.hasText(envBaseUrl)
                && StringUtils.hasText(envApiKey) && StringUtils.hasText(envModel);
        return new Resolved(str(envBaseUrl), on ? envApiKey : null, str(envModel), envDimensions,
                str(envPath), on);
    }

    private static long nz(Long value) {
        return value == null ? 0 : value;
    }

    private static String str(String value) {
        return value == null ? "" : value;
    }
}
