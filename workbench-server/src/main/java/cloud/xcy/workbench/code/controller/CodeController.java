package cloud.xcy.workbench.code.controller;

import cloud.xcy.workbench.code.dto.CodeRepoDtos;
import cloud.xcy.workbench.code.service.CodeRepoService;
import cloud.xcy.workbench.code.vo.CodeDispatchVO;
import cloud.xcy.workbench.code.vo.CodeRepoVO;
import cloud.xcy.workbench.common.api.Result;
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

import java.util.List;

/**
 * 代码工作区：仓库配置、换目录、下发本地同步/编译/打开 OpenIDEA。
 */
@RestController
@RequestMapping("/api/v1/code/repos")
@RequiredArgsConstructor
public class CodeController {

    private final CodeRepoService codeRepoService;

    @GetMapping
    public Result<List<CodeRepoVO>> list(@RequestParam(required = false) Long projectId) {
        return Result.ok(codeRepoService.list(projectId));
    }

    @GetMapping("/{id}")
    public Result<CodeRepoVO> get(@PathVariable Long id) {
        return Result.ok(codeRepoService.get(id));
    }

    @PostMapping
    public Result<CodeRepoVO> create(@Valid @RequestBody CodeRepoDtos.CreateCmd cmd) {
        return Result.ok(codeRepoService.create(cmd));
    }

    @PatchMapping("/{id}")
    public Result<CodeRepoVO> update(@PathVariable Long id,
                                     @Valid @RequestBody CodeRepoDtos.UpdateCmd cmd) {
        return Result.ok(codeRepoService.update(id, cmd));
    }

    @DeleteMapping("/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        codeRepoService.delete(id);
        return Result.ok();
    }

    @PostMapping("/{id}/sync")
    public Result<CodeDispatchVO> sync(@PathVariable Long id) {
        return Result.ok(codeRepoService.sync(id));
    }

    @PostMapping("/{id}/build")
    public Result<CodeDispatchVO> build(@PathVariable Long id) {
        return Result.ok(codeRepoService.build(id));
    }

    @PostMapping("/{id}/dirs")
    public Result<CodeRepoVO> addDir(@PathVariable Long id,
                                     @Valid @RequestBody CodeRepoDtos.DirCmd cmd) {
        return Result.ok(codeRepoService.addDir(id, cmd));
    }

    @PostMapping("/{id}/ide")
    public Result<CodeDispatchVO> openIde(@PathVariable Long id) {
        return Result.ok(codeRepoService.openIde(id));
    }
}
