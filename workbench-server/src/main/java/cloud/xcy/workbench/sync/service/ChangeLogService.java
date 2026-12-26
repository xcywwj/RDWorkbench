package cloud.xcy.workbench.sync.service;

import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.sync.domain.ChangeLog;
import cloud.xcy.workbench.sync.mapper.ChangeLogMapper;
import cloud.xcy.workbench.sync.vo.ChangeVO;
import cloud.xcy.workbench.sync.vo.SyncChangesVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.time.OffsetDateTime;
import java.util.List;

@Service
@RequiredArgsConstructor
public class ChangeLogService {

    private static final int MAX_LIMIT = 500;

    private final ChangeLogMapper changeLogMapper;
    private final CurrentUser currentUser;

    /**
     * 必须在业务写事务内调用：业务成功与变更记录同生共死。
     */
    @Transactional(propagation = Propagation.MANDATORY)
    public void record(String entity, Long entityId, String op, Long version) {
        ChangeLog log = new ChangeLog();
        log.setOrgId(currentUser.orgId());
        log.setEntity(entity);
        log.setEntityId(entityId);
        log.setOp(op);
        log.setVersion(version == null ? 0L : version);
        log.setCreatedAt(OffsetDateTime.now());
        changeLogMapper.insert(log);
    }

    public SyncChangesVO changes(long since, List<String> entities, int limit) {
        int safeLimit = Math.min(Math.max(limit, 1), MAX_LIMIT);
        LambdaQueryWrapper<ChangeLog> wrapper = Wrappers.<ChangeLog>lambdaQuery()
                .eq(ChangeLog::getOrgId, currentUser.orgId())
                .gt(ChangeLog::getSeq, since)
                .in(!entities.isEmpty(), ChangeLog::getEntity, entities)
                .orderByAsc(ChangeLog::getSeq)
                .last("limit " + safeLimit);
        List<ChangeLog> rows = changeLogMapper.selectList(wrapper);
        long lastSeq = rows.isEmpty() ? since : rows.get(rows.size() - 1).getSeq();
        return new SyncChangesVO(rows.stream().map(ChangeVO::from).toList(), lastSeq);
    }
}
