package cloud.xcy.workbench.work.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.work.domain.Project;
import cloud.xcy.workbench.work.dto.ProjectCreateCmd;
import cloud.xcy.workbench.work.dto.ProjectUpdateCmd;
import cloud.xcy.workbench.work.mapper.ProjectMapper;
import cloud.xcy.workbench.work.vo.ProjectVO;
import cloud.xcy.workbench.sync.service.ChangeLogService;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

@Service
@RequiredArgsConstructor
public class ProjectService {

    private static final int MAX_PAGE_SIZE = 100;

    private final ProjectMapper projectMapper;
    private final CurrentUser currentUser;
    private final ChangeLogService changeLogService;

    public PageResult<ProjectVO> page(long page, long size, String keyword, String status) {
        Page<Project> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), MAX_PAGE_SIZE));
        LambdaQueryWrapper<Project> wrapper = Wrappers.<Project>lambdaQuery()
                .eq(Project::getOrgId, currentUser.orgId())
                .eq(StringUtils.hasText(status), Project::getStatus, status)
                .and(StringUtils.hasText(keyword), w -> w
                        .like(Project::getName, keyword)
                        .or()
                        .like(Project::getSummary, keyword))
                .orderByDesc(Project::getUpdatedAt);
        return PageResult.of(projectMapper.selectPage(query, wrapper), ProjectVO::from);
    }

    public ProjectVO get(Long id) {
        return ProjectVO.from(require(id));
    }

    @Audit("project.create")
    @Transactional
    public ProjectVO create(ProjectCreateCmd cmd) {
        Project entity = new Project();
        entity.setOrgId(currentUser.orgId());
        entity.setName(cmd.name());
        entity.setSummary(defaultString(cmd.summary()));
        entity.setStatus(defaultString(cmd.status(), "进行中"));
        entity.setOwner(defaultString(cmd.owner()));
        entity.setProgress(cmd.progress() == null ? 0 : cmd.progress());
        entity.setStartDate(cmd.startDate());
        entity.setDueDate(cmd.dueDate());
        entity.setRisk(defaultString(cmd.risk()));
        entity.setRepoIds("");
        entity.setVersion(0L);
        entity.setDeleted(false);
        projectMapper.insert(entity);
        changeLogService.record("project", entity.getId(), "I", entity.getVersion());
        return ProjectVO.from(entity);
    }

    @Audit("project.update")
    @Transactional
    public ProjectVO update(Long id, ProjectUpdateCmd cmd) {
        Project entity = require(id);
        if (cmd.name() != null) {
            entity.setName(cmd.name());
        }
        if (cmd.summary() != null) {
            entity.setSummary(cmd.summary());
        }
        if (cmd.status() != null) {
            entity.setStatus(cmd.status());
        }
        if (cmd.owner() != null) {
            entity.setOwner(cmd.owner());
        }
        if (cmd.progress() != null) {
            entity.setProgress(cmd.progress());
        }
        if (cmd.startDate() != null) {
            entity.setStartDate(cmd.startDate());
        }
        if (cmd.dueDate() != null) {
            entity.setDueDate(cmd.dueDate());
        }
        if (cmd.risk() != null) {
            entity.setRisk(cmd.risk());
        }
        if (cmd.repoIds() != null) {
            entity.setRepoIds(cmd.repoIds());
        }
        // 以客户端携带的版本做乐观锁条件，冲突时影响行数为 0
        entity.setVersion(cmd.version());
        int rows = projectMapper.updateById(entity);
        if (rows == 0) {
            throw new BizException(ErrorCode.CONFLICT);
        }
        Project updated = projectMapper.selectById(id);
        changeLogService.record("project", id, "U", updated.getVersion());
        return ProjectVO.from(updated);
    }

    @Audit("project.delete")
    @Transactional
    public void delete(Long id) {
        require(id);
        projectMapper.deleteById(id);
        changeLogService.record("project", id, "D", 0L);
    }

    private Project require(Long id) {
        Project entity = projectMapper.selectById(id);
        if (entity == null) {
            throw BizException.notFound("项目");
        }
        if (!entity.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return entity;
    }

    private static String defaultString(String value) {
        return value == null ? "" : value;
    }

    private static String defaultString(String value, String fallback) {
        return StringUtils.hasText(value) ? value : fallback;
    }
}
