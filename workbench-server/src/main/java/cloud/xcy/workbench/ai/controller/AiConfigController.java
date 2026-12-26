package cloud.xcy.workbench.ai.controller;

import cloud.xcy.workbench.ai.service.AiConfigService;
import cloud.xcy.workbench.ai.service.FeishuBot;
import cloud.xcy.workbench.ai.service.FeishuConfigService;
import cloud.xcy.workbench.ai.vo.AiConfigVO;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.common.security.OrgGuard;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/ai")
@RequiredArgsConstructor
public class AiConfigController {

    private final AiConfigService aiConfigService;
    private final FeishuConfigService feishuConfigService;
    private final FeishuBot feishuBot;
    private final CurrentUser currentUser;
    private final OrgGuard orgGuard;

    @GetMapping("/config")
    public Result<AiConfigVO> config() {
        return Result.ok(aiConfigService.get(currentUser.orgId()));
    }

    @PutMapping("/config")
    public Result<AiConfigVO> save(@RequestBody AiConfigService.Cmd cmd) {
        orgGuard.requireAdmin();
        return Result.ok(aiConfigService.save(currentUser.orgId(), cmd));
    }

    @GetMapping("/feishu")
    public Result<FeishuConfigService.VO> feishu() {
        return Result.ok(feishuConfigService.get(currentUser.orgId()));
    }

    @PutMapping("/feishu")
    public Result<FeishuConfigService.VO> saveFeishu(@RequestBody FeishuConfigService.Cmd cmd) {
        orgGuard.requireAdmin();
        return Result.ok(feishuConfigService.save(currentUser.orgId(), cmd));
    }

    public record FeishuSendCmd(String chatId, String text) {
    }

    /** 机器人发消息（验证配置用）。 */
    @org.springframework.web.bind.annotation.PostMapping("/feishu/send")
    public Result<String> sendFeishu(@RequestBody FeishuSendCmd cmd) {
        orgGuard.requireAdmin();
        try {
            feishuBot.sendText(currentUser.orgId(), cmd.chatId(), cmd.text());
            return Result.ok("sent");
        } catch (Exception ex) {
            throw new cloud.xcy.workbench.common.exception.BizException(
                    cloud.xcy.workbench.common.api.ErrorCode.INVALID_STATE, "飞书发送失败，请检查配置");
        }
    }

    /** 只验证 appId/appSecret 能否换到 token，不实际发消息。 */
    @org.springframework.web.bind.annotation.PostMapping("/feishu/check")
    public Result<String> checkFeishu() {
        orgGuard.requireAdmin();
        try {
            feishuBot.tenantToken(currentUser.orgId());
            return Result.ok("ok");
        } catch (Exception ex) {
            throw new cloud.xcy.workbench.common.exception.BizException(
                    cloud.xcy.workbench.common.api.ErrorCode.INVALID_STATE, "飞书校验失败，请检查 appId/appSecret");
        }
    }
}
