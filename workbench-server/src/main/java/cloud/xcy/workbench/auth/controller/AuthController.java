package cloud.xcy.workbench.auth.controller;

import cloud.xcy.workbench.auth.dto.LoginCmd;
import cloud.xcy.workbench.auth.dto.PasswordChangeCmd;
import cloud.xcy.workbench.auth.service.AuthService;
import cloud.xcy.workbench.auth.vo.LoginVO;
import cloud.xcy.workbench.auth.vo.SessionVO;
import cloud.xcy.workbench.auth.vo.UserVO;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.common.support.IpUtils;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Pattern;
import lombok.RequiredArgsConstructor;
import org.springframework.validation.annotation.Validated;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@Validated
@RestController
@RequestMapping("/api/v1/auth")
@RequiredArgsConstructor
public class AuthController {

    private final AuthService authService;

    /** 本地单机版免登录入口；在线版（wb.local.enabled=false）会返回 404。 */
    @PostMapping("/local-login")
    public Result<LoginVO> localLogin() {
        return Result.ok(authService.localLogin());
    }

    @PostMapping("/login")
    public Result<LoginVO> login(@Valid @RequestBody LoginCmd cmd, HttpServletRequest request) {
        return Result.ok(authService.login(cmd, IpUtils.clientIp(request), request.getHeader("User-Agent")));
    }

    @PostMapping("/logout")
    public Result<Void> logout() {
        authService.logout();
        return Result.ok();
    }

    @PutMapping("/password")
    public Result<Void> changePassword(@Valid @RequestBody PasswordChangeCmd cmd) {
        authService.changePassword(cmd);
        return Result.ok();
    }

    @GetMapping("/me")
    public Result<UserVO> me() {
        return Result.ok(authService.me());
    }

    @GetMapping("/sessions")
    public Result<List<SessionVO>> sessions() {
        return Result.ok(authService.sessions());
    }

    @DeleteMapping("/sessions/{clientType}")
    public Result<Void> kick(
            @PathVariable @Pattern(regexp = "mac|win|mobile", message = "必须是 mac/win/mobile") String clientType) {
        authService.kick(clientType);
        return Result.ok();
    }
}
