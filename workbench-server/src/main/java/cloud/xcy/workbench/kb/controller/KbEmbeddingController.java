package cloud.xcy.workbench.kb.controller;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.kb.embedding.EmbeddingClient;
import cloud.xcy.workbench.kb.embedding.EmbeddingConfigService;
import cloud.xcy.workbench.kb.service.KbDocumentService;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/** 设置页「知识库 / 向量检索」：embedding 配置、测试连接、重建向量。 */
@RestController
@RequestMapping("/api/v1/kb/embedding")
@RequiredArgsConstructor
public class KbEmbeddingController {

    private final EmbeddingConfigService settings;
    private final EmbeddingClient embeddingClient;
    private final KbDocumentService documentService;
    private final CurrentUser currentUser;

    @GetMapping
    public Result<EmbeddingConfigService.View> get() {
        return Result.ok(settings.view());
    }

    @PutMapping
    public Result<EmbeddingConfigService.View> save(@RequestBody EmbeddingConfigService.Cmd cmd) {
        return Result.ok(settings.save(cmd));
    }

    @PostMapping("/test")
    public Result<Map<String, Object>> test() {
        float[] vector = embeddingClient.embed("本地知识库连接测试");
        if (vector == null) {
            throw new BizException(ErrorCode.INVALID_STATE,
                    "连接失败：请检查服务地址、API Key、模型与维度");
        }
        return Result.ok(Map.of("dimensions", vector.length));
    }

    @PostMapping("/reindex")
    public Result<Integer> reindex() {
        return Result.ok(documentService.reindexAll());
    }
}
