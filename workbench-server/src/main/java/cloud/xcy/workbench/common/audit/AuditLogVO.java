package cloud.xcy.workbench.common.audit;

import java.time.OffsetDateTime;

public record AuditLogVO(Long id, Long userId, String action, String target, String detail, String ip,
                         OffsetDateTime createdAt) {

    public static AuditLogVO from(AuditLog entity) {
        return new AuditLogVO(entity.getId(), entity.getUserId(), entity.getAction(), entity.getTarget(),
                entity.getDetail(), entity.getIp(), entity.getCreatedAt());
    }
}
