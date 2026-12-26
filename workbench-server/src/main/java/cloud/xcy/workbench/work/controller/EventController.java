package cloud.xcy.workbench.work.controller;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.work.dto.EventDtos;
import cloud.xcy.workbench.work.service.EventService;
import cloud.xcy.workbench.work.vo.EventVO;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.time.OffsetDateTime;

@RestController
@RequestMapping("/api/v1/work/events")
@RequiredArgsConstructor
public class EventController {

    private final EventService eventService;

    @GetMapping
    public Result<PageResult<EventVO>> page(
            @RequestParam(defaultValue = "1") long page,
            @RequestParam(defaultValue = "20") long size,
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE_TIME) OffsetDateTime from,
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE_TIME) OffsetDateTime to) {
        return Result.ok(eventService.page(page, size, from, to));
    }

    @GetMapping("/{id}")
    public Result<EventVO> get(@PathVariable Long id) {
        return Result.ok(eventService.get(id));
    }

    @PostMapping
    public Result<EventVO> create(@Valid @RequestBody EventDtos.Create cmd) {
        return Result.ok(eventService.create(cmd));
    }

    @PatchMapping("/{id}")
    public Result<EventVO> update(@PathVariable Long id, @Valid @RequestBody EventDtos.Update cmd) {
        return Result.ok(eventService.update(id, cmd));
    }

    @DeleteMapping("/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        eventService.delete(id);
        return Result.ok();
    }
}
