package cloud.xcy.workbench.kb.controller;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.kb.dto.MemoryDtos;
import cloud.xcy.workbench.kb.service.MemoryService;
import cloud.xcy.workbench.kb.vo.MemoryVO;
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
@RequestMapping("/api/v1/work/memories")
@RequiredArgsConstructor
public class MemoryController {

    private final MemoryService memoryService;

    @GetMapping
    public Result<PageResult<MemoryVO>> page(@RequestParam(defaultValue = "1") long page,
                                             @RequestParam(defaultValue = "20") long size,
                                             @RequestParam(required = false) String kind,
                                             @RequestParam(required = false) String keyword) {
        return Result.ok(memoryService.page(page, size, kind, keyword));
    }

    @GetMapping("/{id}")
    public Result<MemoryVO> get(@PathVariable Long id) {
        return Result.ok(memoryService.get(id));
    }

    @PostMapping
    public Result<MemoryVO> create(@Valid @RequestBody MemoryDtos.Create cmd) {
        return Result.ok(memoryService.create(cmd));
    }

    @PatchMapping("/{id}")
    public Result<MemoryVO> update(@PathVariable Long id, @Valid @RequestBody MemoryDtos.Update cmd) {
        return Result.ok(memoryService.update(id, cmd));
    }

    @DeleteMapping("/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        memoryService.delete(id);
        return Result.ok();
    }
}
