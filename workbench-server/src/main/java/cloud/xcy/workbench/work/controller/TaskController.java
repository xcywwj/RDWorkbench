package cloud.xcy.workbench.work.controller;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.work.dto.TaskCreateCmd;
import cloud.xcy.workbench.work.dto.TaskMoveCmd;
import cloud.xcy.workbench.work.dto.TaskUpdateCmd;
import cloud.xcy.workbench.work.service.TaskService;
import cloud.xcy.workbench.work.vo.TaskVO;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/work/tasks")
@RequiredArgsConstructor
public class TaskController {

    private final TaskService taskService;

    @GetMapping
    public Result<PageResult<TaskVO>> page(@RequestParam(defaultValue = "1") long page,
                                           @RequestParam(defaultValue = "20") long size,
                                           @RequestParam(required = false) Long projectId,
                                           @RequestParam(required = false) String status,
                                           @RequestParam(required = false) String priority,
                                           @RequestParam(required = false) String keyword) {
        return Result.ok(taskService.page(page, size, projectId, status, priority, keyword));
    }

    @GetMapping("/{id}")
    public Result<TaskVO> get(@PathVariable Long id) {
        return Result.ok(taskService.get(id));
    }

    @PostMapping
    public Result<TaskVO> create(@Valid @RequestBody TaskCreateCmd cmd) {
        return Result.ok(taskService.create(cmd));
    }

    /** 看板拖动：改状态 + 插到 beforeId 之前（beforeId 空 = 列尾），服务端整列重排 sort。 */
    @PostMapping("/{id}/move")
    public Result<TaskVO> move(@PathVariable Long id, @Valid @RequestBody TaskMoveCmd cmd) {
        return Result.ok(taskService.moveTask(id, cmd.status(), cmd.beforeId()));
    }

    @PatchMapping("/{id}")
    public Result<TaskVO> update(@PathVariable Long id, @Valid @RequestBody TaskUpdateCmd cmd) {
        return Result.ok(taskService.update(id, cmd));
    }

    @DeleteMapping("/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        taskService.delete(id);
        return Result.ok();
    }
}
