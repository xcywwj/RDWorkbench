package cloud.xcy.workbench.kb.controller;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.kb.dto.TalkDtos;
import cloud.xcy.workbench.kb.service.TalkService;
import cloud.xcy.workbench.kb.vo.TalkVO;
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
@RequestMapping("/api/v1/work/talks")
@RequiredArgsConstructor
public class TalkController {

    private final TalkService talkService;

    @GetMapping
    public Result<PageResult<TalkVO>> page(@RequestParam(defaultValue = "1") long page,
                                           @RequestParam(defaultValue = "20") long size,
                                           @RequestParam(required = false) String keyword) {
        return Result.ok(talkService.page(page, size, keyword));
    }

    @GetMapping("/{id}")
    public Result<TalkVO> get(@PathVariable Long id) {
        return Result.ok(talkService.get(id));
    }

    @PostMapping
    public Result<TalkVO> create(@Valid @RequestBody TalkDtos.Create cmd) {
        return Result.ok(talkService.create(cmd));
    }

    @PatchMapping("/{id}")
    public Result<TalkVO> update(@PathVariable Long id, @Valid @RequestBody TalkDtos.Update cmd) {
        return Result.ok(talkService.update(id, cmd));
    }

    @DeleteMapping("/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        talkService.delete(id);
        return Result.ok();
    }
}
