package cloud.xcy.workbench.sync.vo;

import cloud.xcy.workbench.sync.domain.ChangeLog;

import java.time.OffsetDateTime;

public record ChangeVO(Long seq, String entity, Long entityId, String op, Long version,
                       OffsetDateTime createdAt) {

    public static ChangeVO from(ChangeLog log) {
        return new ChangeVO(log.getSeq(), log.getEntity(), log.getEntityId(), log.getOp(),
                log.getVersion(), log.getCreatedAt());
    }
}
