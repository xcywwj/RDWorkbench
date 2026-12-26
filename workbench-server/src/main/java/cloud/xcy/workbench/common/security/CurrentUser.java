package cloud.xcy.workbench.common.security;

import cn.dev33.satoken.stp.StpUtil;
import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import org.springframework.stereotype.Component;

/**
 * 当前登录用户上下文。
 * orgId 在登录时写入 token session，避免每个请求都查一次用户表。
 */
@Component
public class CurrentUser {

    public Long id() {
        return StpUtil.getLoginIdAsLong();
    }

    public Long orgId() {
        Object value = StpUtil.getSession().get("orgId");
        if (value == null) {
            throw new BizException(ErrorCode.UNAUTHORIZED, "登录会话缺少组织信息，请重新登录");
        }
        return Long.valueOf(value.toString());
    }
}
