package cloud.xcy.workbench.common.audit;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.exception.BizException;
import cn.dev33.satoken.stp.StpUtil;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

@Service
@RequiredArgsConstructor
public class AuditLogService {

    private final AuditLogMapper auditLogMapper;

    public PageResult<AuditLogVO> page(long page, long size, String action, Long userId) {
        requireAdmin();
        Page<AuditLog> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 100));
        LambdaQueryWrapper<AuditLog> wrapper = Wrappers.<AuditLog>lambdaQuery()
                .eq(AuditLog::getOrgId, StpUtil.getSession().get("orgId"))
                .eq(StringUtils.hasText(action), AuditLog::getAction, action)
                .eq(userId != null, AuditLog::getUserId, userId)
                .orderByDesc(AuditLog::getId);
        return PageResult.of(auditLogMapper.selectPage(query, wrapper), AuditLogVO::from);
    }

    private void requireAdmin() {
        var roles = StpUtil.getRoleList();
        if (!roles.contains("OWNER") && !roles.contains("ADMIN")) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
    }
}
