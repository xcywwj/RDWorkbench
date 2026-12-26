package cloud.xcy.workbench.schedule.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.common.security.OrgGuard;
import cloud.xcy.workbench.schedule.service.ScheduleDtos;
import cloud.xcy.workbench.schedule.service.ScheduleService;
import cloud.xcy.workbench.schedule.vo.ScheduledJobVO;
import cloud.xcy.workbench.schedule.vo.ScheduledRunVO;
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

import java.util.List;

@RestController
@RequestMapping("/api/v1/schedule")
@RequiredArgsConstructor
public class ScheduleController {

    private final ScheduleService scheduleService;
    private final OrgGuard orgGuard;

    @GetMapping("/jobs")
    public Result<List<ScheduledJobVO>> jobs() {
        return Result.ok(scheduleService.jobs());
    }

    @PostMapping("/jobs")
    public Result<ScheduledJobVO> create(@RequestBody ScheduleDtos.JobCmd cmd) {
        orgGuard.requireAdmin();
        return Result.ok(scheduleService.create(cmd));
    }

    @PatchMapping("/jobs/{id}")
    public Result<ScheduledJobVO> update(@PathVariable Long id, @RequestBody ScheduleDtos.JobCmd cmd) {
        orgGuard.requireAdmin();
        return Result.ok(scheduleService.update(id, cmd));
    }

    @DeleteMapping("/jobs/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        orgGuard.requireAdmin();
        scheduleService.delete(id);
        return Result.ok();
    }

    @PostMapping("/jobs/{id}/run")
    public Result<ScheduledJobVO> run(@PathVariable Long id) {
        orgGuard.requireAdmin();
        return Result.ok(scheduleService.runNow(id));
    }

    @GetMapping("/runs")
    public Result<List<ScheduledRunVO>> runs(@RequestParam(required = false) Long jobId) {
        return Result.ok(scheduleService.runs(jobId));
    }
}
