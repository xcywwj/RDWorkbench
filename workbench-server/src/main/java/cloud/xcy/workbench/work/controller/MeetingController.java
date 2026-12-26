package cloud.xcy.workbench.work.controller;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.work.dto.MeetingDtos;
import cloud.xcy.workbench.work.service.MeetingService;
import cloud.xcy.workbench.work.vo.MeetingVO;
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
@RequestMapping("/api/v1/work/meetings")
@RequiredArgsConstructor
public class MeetingController {

    private final MeetingService meetingService;

    @GetMapping
    public Result<PageResult<MeetingVO>> page(@RequestParam(defaultValue = "1") long page,
                                              @RequestParam(defaultValue = "20") long size,
                                              @RequestParam(required = false) String keyword) {
        return Result.ok(meetingService.page(page, size, keyword));
    }

    @GetMapping("/{id}")
    public Result<MeetingVO> get(@PathVariable Long id) {
        return Result.ok(meetingService.get(id));
    }

    @PostMapping
    public Result<MeetingVO> create(@Valid @RequestBody MeetingDtos.Create cmd) {
        return Result.ok(meetingService.create(cmd));
    }

    @PatchMapping("/{id}")
    public Result<MeetingVO> update(@PathVariable Long id, @Valid @RequestBody MeetingDtos.Update cmd) {
        return Result.ok(meetingService.update(id, cmd));
    }

    @DeleteMapping("/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        meetingService.delete(id);
        return Result.ok();
    }
}
