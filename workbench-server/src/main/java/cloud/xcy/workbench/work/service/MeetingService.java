package cloud.xcy.workbench.work.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.agent.service.MeetingInsightService;
import cloud.xcy.workbench.work.domain.Meeting;
import cloud.xcy.workbench.work.dto.MeetingDtos;
import cloud.xcy.workbench.work.mapper.MeetingMapper;
import cloud.xcy.workbench.work.vo.MeetingVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.LocalDate;

@Service
@RequiredArgsConstructor
public class MeetingService {

    private final MeetingMapper meetingMapper;
    private final CurrentUser currentUser;
    private final MeetingInsightService meetingInsightService;

    public PageResult<MeetingVO> page(long page, long size, String keyword) {
        Page<Meeting> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 100));
        LambdaQueryWrapper<Meeting> wrapper = Wrappers.<Meeting>lambdaQuery()
                .eq(Meeting::getOrgId, currentUser.orgId())
                .like(StringUtils.hasText(keyword), Meeting::getTitle, keyword)
                .orderByDesc(Meeting::getMeetDate)
                .orderByDesc(Meeting::getId);
        return PageResult.of(meetingMapper.selectPage(query, wrapper), MeetingVO::from);
    }

    public MeetingVO get(Long id) {
        return MeetingVO.from(require(id));
    }

    @Audit("meeting.create")
    @Transactional
    public MeetingVO create(MeetingDtos.Create cmd) {
        Meeting entity = new Meeting();
        entity.setOrgId(currentUser.orgId());
        entity.setTitle(cmd.title());
        entity.setMeetDate(cmd.meetDate() == null ? LocalDate.now() : cmd.meetDate());
        entity.setAttendees(cmd.attendees() == null ? "" : cmd.attendees());
        entity.setMinutes(cmd.minutes() == null ? "" : cmd.minutes());
        meetingMapper.insert(entity);
        // 纪要落库后，管家主动看一遍：有没有要新增的任务（事务提交后异步跑，不阻塞保存）
        meetingInsightService.reviewAfterSave(entity.getOrgId(), entity.getId());
        return MeetingVO.from(entity);
    }

    @Audit("meeting.update")
    @Transactional
    public MeetingVO update(Long id, MeetingDtos.Update cmd) {
        Meeting entity = require(id);
        if (cmd.title() != null) {
            entity.setTitle(cmd.title());
        }
        if (cmd.meetDate() != null) {
            entity.setMeetDate(cmd.meetDate());
        }
        if (cmd.attendees() != null) {
            entity.setAttendees(cmd.attendees());
        }
        if (cmd.minutes() != null) {
            entity.setMinutes(cmd.minutes());
        }
        meetingMapper.updateById(entity);
        meetingInsightService.reviewAfterSave(entity.getOrgId(), id);
        return MeetingVO.from(meetingMapper.selectById(id));
    }

    @Audit("meeting.delete")
    @Transactional
    public void delete(Long id) {
        require(id);
        meetingMapper.deleteById(id);
    }

    private Meeting require(Long id) {
        Meeting entity = meetingMapper.selectById(id);
        if (entity == null) {
            throw BizException.notFound("会议");
        }
        if (!entity.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return entity;
    }
}
