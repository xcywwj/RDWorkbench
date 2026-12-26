package cloud.xcy.workbench.push.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.push.dto.RegisterPushCmd;
import cloud.xcy.workbench.push.service.PushService;
import cloud.xcy.workbench.push.vo.PushTestVO;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/push")
@RequiredArgsConstructor
public class PushController {

    private final PushService pushService;
    private final CurrentUser currentUser;

    @PostMapping("/tokens")
    public Result<Void> register(@Valid @RequestBody RegisterPushCmd cmd) {
        pushService.register(currentUser.orgId(), currentUser.id(), cmd);
        return Result.ok();
    }

    @DeleteMapping("/tokens/{deviceId}")
    public Result<Void> unregister(@PathVariable String deviceId) {
        pushService.unregister(currentUser.id(), deviceId);
        return Result.ok();
    }

    @GetMapping("/tokens")
    public Result<Integer> count() {
        return Result.ok(pushService.count(currentUser.orgId(), currentUser.id()));
    }

    @PostMapping("/test")
    public Result<PushTestVO> test() {
        return Result.ok(pushService.test(currentUser.orgId(), currentUser.id()));
    }
}
