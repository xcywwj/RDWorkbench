package cloud.xcy.workbench.bootstrap;

import cloud.xcy.workbench.auth.domain.SysRole;
import cloud.xcy.workbench.auth.domain.SysUser;
import cloud.xcy.workbench.auth.mapper.SysRoleMapper;
import cloud.xcy.workbench.auth.mapper.SysUserMapper;
import cloud.xcy.workbench.auth.mapper.SysUserRoleMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Component;

import java.security.SecureRandom;
import java.util.Base64;

/**
 * 空库首次启动时创建管理员。
 * 密码优先取 WB_ADMIN_PASSWORD；未配置时生成一次性随机密码并打印到日志，
 * 不再使用 admin123 这类公开默认口令。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class AdminInitializer implements ApplicationRunner {

    private final SysUserMapper userMapper;
    private final SysRoleMapper roleMapper;
    private final SysUserRoleMapper userRoleMapper;
    private final PasswordEncoder passwordEncoder;

    @Value("${wb.admin.username}")
    private String username;

    @Value("${wb.admin.password}")
    private String password;

    @Override
    public void run(ApplicationArguments args) {
        Long count = userMapper.selectCount(null);
        if (count != null && count > 0) {
            return;
        }
        boolean generated = password == null || password.isBlank();
        String effective = generated ? randomPassword() : password;
        SysUser user = new SysUser();
        user.setUsername(username);
        user.setPasswordHash(passwordEncoder.encode(effective));
        user.setNickname("管理员");
        user.setAvatar("");
        user.setStatus(1);
        user.setOrgId(1L);
        userMapper.insert(user);

        SysRole owner = roleMapper.selectOne(Wrappers.<SysRole>lambdaQuery().eq(SysRole::getCode, "OWNER"));
        if (owner != null) {
            userRoleMapper.insertIgnore(user.getId(), owner.getId());
        }
        if (generated) {
            log.warn("已创建初始管理员 [{}]，一次性随机密码：{}（仅本行日志可见，请立即登录并修改）",
                    username, effective);
        } else {
            log.warn("已创建初始管理员 [{}]，密码来自 WB_ADMIN_PASSWORD，请登录后尽快修改", username);
        }
    }

    private static String randomPassword() {
        byte[] raw = new byte[18];
        new SecureRandom().nextBytes(raw);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(raw);
    }
}
