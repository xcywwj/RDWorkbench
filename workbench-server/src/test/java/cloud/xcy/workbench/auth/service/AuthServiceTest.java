package cloud.xcy.workbench.auth.service;

import cloud.xcy.workbench.auth.domain.SysLoginLog;
import cloud.xcy.workbench.auth.domain.SysUser;
import cloud.xcy.workbench.auth.dto.LoginCmd;
import cloud.xcy.workbench.auth.mapper.SysDeviceMapper;
import cloud.xcy.workbench.auth.mapper.SysLoginLogMapper;
import cloud.xcy.workbench.auth.mapper.SysUserMapper;
import cloud.xcy.workbench.auth.mapper.SysUserRoleMapper;
import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.security.crypto.password.PasswordEncoder;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class AuthServiceTest {

    @Mock
    private SysUserMapper userMapper;
    @Mock
    private SysUserRoleMapper userRoleMapper;
    @Mock
    private SysDeviceMapper deviceMapper;
    @Mock
    private SysLoginLogMapper loginLogMapper;
    @Mock
    private PasswordEncoder passwordEncoder;
    @Mock
    private LoginAttemptGuard loginGuard;

    @InjectMocks
    private AuthService authService;

    @Test
    void wrongPasswordThrowsLoginFailedAndWritesLog() {
        SysUser user = new SysUser();
        user.setId(1L);
        user.setUsername("admin");
        user.setPasswordHash("$2a$10$hash");
        user.setStatus(1);
        user.setOrgId(1L);
        when(userMapper.selectOne(any())).thenReturn(user);
        when(passwordEncoder.matches("bad", user.getPasswordHash())).thenReturn(false);

        LoginCmd cmd = new LoginCmd("admin", "bad", "mac", "MacBook");
        BizException ex = assertThrows(BizException.class,
                () -> authService.login(cmd, "127.0.0.1", "test-agent"));

        assertEquals(ErrorCode.LOGIN_FAILED.getCode(), ex.getCode());
        verify(loginLogMapper).insert(any(SysLoginLog.class));
    }

    @Test
    void disabledAccountIsRejected() {
        SysUser user = new SysUser();
        user.setId(1L);
        user.setUsername("admin");
        user.setPasswordHash("hash");
        user.setStatus(0);
        user.setOrgId(1L);
        when(userMapper.selectOne(any())).thenReturn(user);
        when(passwordEncoder.matches("ok", "hash")).thenReturn(true);

        LoginCmd cmd = new LoginCmd("admin", "ok", "win", "PC");
        BizException ex = assertThrows(BizException.class,
                () -> authService.login(cmd, "127.0.0.1", "test-agent"));

        assertEquals(ErrorCode.ACCOUNT_DISABLED.getCode(), ex.getCode());
    }
}
