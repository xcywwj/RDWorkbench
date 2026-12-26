package cloud.xcy.workbench.work.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.work.domain.TaskItem;
import cloud.xcy.workbench.work.dto.TaskCreateCmd;
import cloud.xcy.workbench.work.dto.TaskUpdateCmd;
import cloud.xcy.workbench.work.mapper.ProjectMapper;
import cloud.xcy.workbench.work.mapper.TaskMapper;
import cloud.xcy.workbench.work.vo.TaskVO;
import cloud.xcy.workbench.sync.service.ChangeLogService;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.util.ArrayList;
import java.util.List;

@Service
@RequiredArgsConstructor
public class TaskService {

    private static final int MAX_PAGE_SIZE = 100;

    private final TaskMapper taskMapper;
    private final ProjectMapper projectMapper;
    private final CurrentUser currentUser;
    private final ChangeLogService changeLogService;

    public PageResult<TaskVO> page(long page, long size, Long projectId, String status, String priority,
                                   String keyword) {
        Page<TaskItem> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), MAX_PAGE_SIZE));
        LambdaQueryWrapper<TaskItem> wrapper = Wrappers.<TaskItem>lambdaQuery()
                .eq(TaskItem::getOrgId, currentUser.orgId())
                .eq(projectId != null, TaskItem::getProjectId, projectId)
                .eq(StringUtils.hasText(status), TaskItem::getStatus, status)
                .eq(StringUtils.hasText(priority), TaskItem::getPriority, priority)
                .like(StringUtils.hasText(keyword), TaskItem::getTitle, keyword)
                .orderByAsc(TaskItem::getSort)
                .orderByDesc(TaskItem::getUpdatedAt);
        return PageResult.of(taskMapper.selectPage(query, wrapper), TaskVO::from);
    }

    public TaskVO get(Long id) {
        return TaskVO.from(require(id));
    }

    @Audit("task.create")
    @Transactional
    public TaskVO create(TaskCreateCmd cmd) {
        TaskItem entity = new TaskItem();
        entity.setOrgId(currentUser.orgId());
        entity.setProjectId(requireProject(cmd.projectId()));
        entity.setTitle(cmd.title());
        entity.setDetail(cmd.detail() == null ? "" : cmd.detail());
        entity.setAssignee(cmd.assignee() == null ? "" : cmd.assignee());
        entity.setStatus(StringUtils.hasText(cmd.status()) ? cmd.status() : "待办");
        entity.setPriority(StringUtils.hasText(cmd.priority()) ? cmd.priority() : "中");
        entity.setDueDate(cmd.dueDate());
        entity.setSort(cmd.sort() == null ? 0 : cmd.sort());
        entity.setVersion(0L);
        entity.setDeleted(false);
        taskMapper.insert(entity);
        changeLogService.record("task", entity.getId(), "I", entity.getVersion());
        return TaskVO.from(entity);
    }

    @Audit("task.update")
    @Transactional
    public TaskVO update(Long id, TaskUpdateCmd cmd) {
        TaskItem entity = require(id);
        if (cmd.title() != null) {
            entity.setTitle(cmd.title());
        }
        if (cmd.detail() != null) {
            entity.setDetail(cmd.detail());
        }
        if (cmd.assignee() != null) {
            entity.setAssignee(cmd.assignee());
        }
        if (cmd.status() != null) {
            entity.setStatus(cmd.status());
        }
        if (cmd.priority() != null) {
            entity.setPriority(cmd.priority());
        }
        if (cmd.projectId() != null) {
            entity.setProjectId(requireProject(cmd.projectId()));
        }
        if (cmd.dueDate() != null) {
            entity.setDueDate(cmd.dueDate());
        }
        if (cmd.sort() != null) {
            entity.setSort(cmd.sort());
        }
        entity.setVersion(cmd.version());
        int rows = taskMapper.updateById(entity);
        if (rows == 0) {
            throw new BizException(ErrorCode.CONFLICT);
        }
        TaskItem updated = taskMapper.selectById(id);
        changeLogService.record("task", id, "U", updated.getVersion());
        return TaskVO.from(updated);
    }

    @Audit("task.delete")
    @Transactional
    public void delete(Long id) {
        require(id);
        taskMapper.deleteById(id);
        changeLogService.record("task", id, "D", 0L);
    }

    /**
     * 看板拖动：把任务移到指定状态并插到 beforeId 之前（beforeId 为空 = 列尾）。
     * 服务端按「整列」重排 sort（0..n-1），避免客户端只重排已加载子集造成 sort 撞车 / 分页重复。
     */
    @Transactional
    public TaskVO moveTask(Long id, String status, Long beforeId) {
        TaskItem task = require(id);
        String targetStatus = StringUtils.hasText(status) ? status : task.getStatus();
        String oldStatus = task.getStatus();

        List<TaskItem> target = taskMapper.selectList(Wrappers.<TaskItem>lambdaQuery()
                .eq(TaskItem::getOrgId, currentUser.orgId())
                .eq(TaskItem::getStatus, targetStatus)
                .ne(TaskItem::getId, id)
                .orderByAsc(TaskItem::getSort)
                .orderByDesc(TaskItem::getUpdatedAt)
                .orderByDesc(TaskItem::getId));

        int index = target.size();
        if (beforeId != null && beforeId > 0) {
            for (int i = 0; i < target.size(); i++) {
                if (target.get(i).getId().equals(beforeId)) {
                    index = i;
                    break;
                }
            }
        }

        List<Long> ordered = new ArrayList<>();
        for (int i = 0; i < target.size(); i++) {
            if (i == index) {
                ordered.add(id);
            }
            ordered.add(target.get(i).getId());
        }
        if (index >= target.size()) {
            ordered.add(id);
        }

        for (int i = 0; i < ordered.size(); i++) {
            taskMapper.update(null, Wrappers.<TaskItem>lambdaUpdate()
                    .eq(TaskItem::getId, ordered.get(i))
                    .eq(TaskItem::getOrgId, currentUser.orgId())
                    .set(TaskItem::getSort, i));
        }

        if (!targetStatus.equals(oldStatus)) {
            taskMapper.update(null, Wrappers.<TaskItem>lambdaUpdate()
                    .eq(TaskItem::getId, id)
                    .eq(TaskItem::getOrgId, currentUser.orgId())
                    .set(TaskItem::getStatus, targetStatus));
            // 原列也重排，去掉空档
            List<TaskItem> source = taskMapper.selectList(Wrappers.<TaskItem>lambdaQuery()
                    .eq(TaskItem::getOrgId, currentUser.orgId())
                    .eq(TaskItem::getStatus, oldStatus)
                    .orderByAsc(TaskItem::getSort)
                    .orderByDesc(TaskItem::getUpdatedAt)
                    .orderByDesc(TaskItem::getId));
            for (int i = 0; i < source.size(); i++) {
                taskMapper.update(null, Wrappers.<TaskItem>lambdaUpdate()
                        .eq(TaskItem::getId, source.get(i).getId())
                        .eq(TaskItem::getOrgId, currentUser.orgId())
                        .set(TaskItem::getSort, i));
            }
        }

        TaskItem updated = taskMapper.selectById(id);
        changeLogService.record("task", id, "U", updated.getVersion());
        return TaskVO.from(updated);
    }

    /**
     * 所属项目必须属于当前组织；0 表示未归属。防止把任务挂到别的组织的项目上。
     */
    private Long requireProject(Long projectId) {
        if (projectId == null || projectId <= 0) {
            return 0L;
        }
        boolean exists = projectMapper.selectCount(Wrappers.<cloud.xcy.workbench.work.domain.Project>lambdaQuery()
                .eq(cloud.xcy.workbench.work.domain.Project::getId, projectId)
                .eq(cloud.xcy.workbench.work.domain.Project::getOrgId, currentUser.orgId())) > 0;
        if (!exists) {
            throw BizException.notFound("项目");
        }
        return projectId;
    }

    private TaskItem require(Long id) {
        TaskItem entity = taskMapper.selectById(id);
        if (entity == null) {
            throw BizException.notFound("任务");
        }
        if (!entity.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return entity;
    }
}
