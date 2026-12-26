package cloud.xcy.workbench.schedule.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.schedule.domain.ScheduledJob;
import cloud.xcy.workbench.schedule.domain.ScheduledRun;
import cloud.xcy.workbench.schedule.mapper.ScheduledJobMapper;
import cloud.xcy.workbench.schedule.mapper.ScheduledRunMapper;
import cloud.xcy.workbench.schedule.vo.ScheduledJobVO;
import cloud.xcy.workbench.schedule.vo.ScheduledRunVO;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.OffsetDateTime;
import java.util.List;

@Service
@RequiredArgsConstructor
public class ScheduleService {

    private final ScheduledJobMapper jobMapper;
    private final ScheduledRunMapper runMapper;
    private final CurrentUser currentUser;
    private final JobRunner jobRunner;

    public List<ScheduledJobVO> jobs() {
        return jobMapper.selectList(Wrappers.<ScheduledJob>lambdaQuery()
                        .eq(ScheduledJob::getOrgId, currentUser.orgId())
                        .orderByAsc(ScheduledJob::getId))
                .stream().map(ScheduledJobVO::from).toList();
    }

    @Transactional
    public ScheduledJobVO create(ScheduleDtos.JobCmd cmd) {
        ScheduledJob job = new ScheduledJob();
        job.setOrgId(currentUser.orgId());
        apply(job, cmd);
        job.setCreatedAt(OffsetDateTime.now());
        job.setUpdatedAt(OffsetDateTime.now());
        jobMapper.insert(job);
        return ScheduledJobVO.from(job);
    }

    @Transactional
    public ScheduledJobVO update(Long id, ScheduleDtos.JobCmd cmd) {
        ScheduledJob job = require(id);
        apply(job, cmd);
        job.setUpdatedAt(OffsetDateTime.now());
        jobMapper.updateById(job);
        return ScheduledJobVO.from(jobMapper.selectById(id));
    }

    public void delete(Long id) {
        require(id);
        jobMapper.deleteById(id);
    }

    public ScheduledJobVO runNow(Long id) {
        ScheduledJob job = require(id);
        jobRunner.run(job, "manual");
        return ScheduledJobVO.from(jobMapper.selectById(id));
    }

    public List<ScheduledRunVO> runs(Long jobId) {
        return runMapper.selectList(Wrappers.<ScheduledRun>lambdaQuery()
                        .eq(ScheduledRun::getOrgId, currentUser.orgId())
                        .eq(jobId != null, ScheduledRun::getJobId, jobId)
                        .orderByDesc(ScheduledRun::getId)
                        .last("limit 50"))
                .stream().map(ScheduledRunVO::from).toList();
    }

    private ScheduledJob require(Long id) {
        ScheduledJob job = jobMapper.selectById(id);
        if (job == null) {
            throw BizException.notFound("定时任务");
        }
        if (!job.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return job;
    }

    private void apply(ScheduledJob job, ScheduleDtos.JobCmd cmd) {
        if (cmd.name() != null) job.setName(cmd.name());
        if (cmd.handler() != null) job.setHandler(cmd.handler());
        if (cmd.cronExpr() != null) job.setCronExpr(cmd.cronExpr());
        if (cmd.enabled() != null) job.setEnabled(cmd.enabled());
    }
}
