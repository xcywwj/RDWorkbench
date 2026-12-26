package cloud.xcy.workbench.work.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.work.domain.WorkEvent;
import cloud.xcy.workbench.work.dto.EventDtos;
import cloud.xcy.workbench.work.mapper.WorkEventMapper;
import cloud.xcy.workbench.work.vo.EventVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.OffsetDateTime;

@Service
@RequiredArgsConstructor
public class EventService {

    private final WorkEventMapper eventMapper;
    private final CurrentUser currentUser;

    public PageResult<EventVO> page(long page, long size, OffsetDateTime from, OffsetDateTime to) {
        Page<WorkEvent> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 100));
        LambdaQueryWrapper<WorkEvent> wrapper = Wrappers.<WorkEvent>lambdaQuery()
                .eq(WorkEvent::getOrgId, currentUser.orgId())
                .ge(from != null, WorkEvent::getStartAt, from)
                .le(to != null, WorkEvent::getStartAt, to)
                .orderByAsc(WorkEvent::getStartAt);
        return PageResult.of(eventMapper.selectPage(query, wrapper), EventVO::from);
    }

    public EventVO get(Long id) {
        return EventVO.from(require(id));
    }

    @Audit("event.create")
    @Transactional
    public EventVO create(EventDtos.Create cmd) {
        WorkEvent entity = new WorkEvent();
        entity.setOrgId(currentUser.orgId());
        entity.setTitle(cmd.title());
        entity.setStartAt(cmd.startAt());
        entity.setEndAt(cmd.endAt());
        entity.setType(cmd.type() == null ? "日程" : cmd.type());
        entity.setNote(cmd.note() == null ? "" : cmd.note());
        eventMapper.insert(entity);
        return EventVO.from(entity);
    }

    @Audit("event.update")
    @Transactional
    public EventVO update(Long id, EventDtos.Update cmd) {
        WorkEvent entity = require(id);
        if (cmd.title() != null) {
            entity.setTitle(cmd.title());
        }
        if (cmd.startAt() != null) {
            entity.setStartAt(cmd.startAt());
        }
        if (cmd.endAt() != null) {
            entity.setEndAt(cmd.endAt());
        }
        if (cmd.type() != null) {
            entity.setType(cmd.type());
        }
        if (cmd.note() != null) {
            entity.setNote(cmd.note());
        }
        eventMapper.updateById(entity);
        return EventVO.from(eventMapper.selectById(id));
    }

    @Audit("event.delete")
    @Transactional
    public void delete(Long id) {
        require(id);
        eventMapper.deleteById(id);
    }

    private WorkEvent require(Long id) {
        WorkEvent entity = eventMapper.selectById(id);
        if (entity == null) {
            throw BizException.notFound("日程");
        }
        if (!entity.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return entity;
    }
}
