package cloud.xcy.workbench.common.security;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cn.dev33.satoken.stp.StpUtil;
import org.springframework.stereotype.Component;

import java.util.List;

/**
 * 组织级管理动作的权限校验。
 * 目前角色来自 sys_user_role（平台级）；多组织各自管理员上线后，应改为按
 * sys_user_org.role + 当前 orgId 判断，这里预留统一入口。
 */
@Component
public class OrgGuard {

    private static final List<String> ADMIN_ROLES = List.of("OWNER", "ADMIN");

    public void requireAdmin() {
        if (!StpUtil.isLogin()) {
            throw new BizException(ErrorCode.UNAUTHORIZED);
        }
        List<String> roles = StpUtil.getRoleList();
        if (roles == null || roles.stream().noneMatch(ADMIN_ROLES::contains)) {
            throw new BizException(ErrorCode.FORBIDDEN, "需要管理员权限");
        }
    }
}
