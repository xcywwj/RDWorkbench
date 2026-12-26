package cloud.xcy.workbench.common.audit;

import cloud.xcy.workbench.common.support.IpUtils;
import cn.dev33.satoken.stp.StpUtil;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.aspectj.lang.ProceedingJoinPoint;
import org.aspectj.lang.annotation.Around;
import org.aspectj.lang.annotation.Aspect;
import org.springframework.stereotype.Component;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;

/**
 * 写操作审计：业务成功后再落库，审计失败不影响主流程。
 */
@Slf4j
@Aspect
@Component
@RequiredArgsConstructor
public class AuditAspect {

    private static final int MAX_DETAIL = 2000;

    private final AuditLogMapper auditLogMapper;
    private final ObjectMapper objectMapper;

    @Around("@annotation(audit)")
    public Object around(ProceedingJoinPoint joinPoint, Audit audit) throws Throwable {
        Object result = joinPoint.proceed();
        try {
            record(joinPoint, audit);
        } catch (Exception ex) {
            log.warn("audit write failed, action={}", audit.value(), ex);
        }
        return result;
    }

    private void record(ProceedingJoinPoint joinPoint, Audit audit) throws Exception {
        Long userId = StpUtil.isLogin() ? StpUtil.getLoginIdAsLong() : null;
        Long orgId = currentOrgId(userId);
        String target = joinPoint.getTarget().getClass().getSimpleName()
                + "." + joinPoint.getSignature().getName();
        String detail = objectMapper.writeValueAsString(joinPoint.getArgs());
        if (detail.length() > MAX_DETAIL) {
            detail = detail.substring(0, MAX_DETAIL);
        }
        auditLogMapper.insertRecord(userId, orgId, audit.value(), target, detail, clientIp());
    }

    private Long currentOrgId(Long userId) {
        if (userId == null) {
            return null;
        }
        try {
            Object value = StpUtil.getSession().get("orgId");
            return value == null ? null : Long.valueOf(value.toString());
        } catch (Exception ex) {
            return null;
        }
    }

    private String clientIp() {
        if (RequestContextHolder.getRequestAttributes() instanceof ServletRequestAttributes attributes) {
            return IpUtils.clientIp(attributes.getRequest());
        }
        return "";
    }
}
