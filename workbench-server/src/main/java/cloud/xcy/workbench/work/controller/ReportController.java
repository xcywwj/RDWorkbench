package cloud.xcy.workbench.work.controller;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.work.dto.ReportDtos;
import cloud.xcy.workbench.work.service.ReportService;
import cloud.xcy.workbench.work.vo.ReportVO;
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
@RequestMapping("/api/v1/work/reports")
@RequiredArgsConstructor
public class ReportController {

    private final ReportService reportService;

    @GetMapping
    public Result<PageResult<ReportVO>> page(@RequestParam(defaultValue = "1") long page,
                                             @RequestParam(defaultValue = "20") long size,
                                             @RequestParam(required = false) String kind,
                                             @RequestParam(required = false) String keyword) {
        return Result.ok(reportService.page(page, size, kind, keyword));
    }

    @GetMapping("/{id}")
    public Result<ReportVO> get(@PathVariable Long id) {
        return Result.ok(reportService.get(id));
    }

    @PostMapping
    public Result<ReportVO> create(@Valid @RequestBody ReportDtos.Create cmd) {
        return Result.ok(reportService.create(cmd));
    }

    @PatchMapping("/{id}")
    public Result<ReportVO> update(@PathVariable Long id, @Valid @RequestBody ReportDtos.Update cmd) {
        return Result.ok(reportService.update(id, cmd));
    }

    @DeleteMapping("/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        reportService.delete(id);
        return Result.ok();
    }
}
