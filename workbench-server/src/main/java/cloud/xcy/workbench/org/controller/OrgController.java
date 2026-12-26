package cloud.xcy.workbench.org.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.org.dto.OrgCreateCmd;
import cloud.xcy.workbench.org.dto.OrgUpdateCmd;
import cloud.xcy.workbench.org.service.OrgService;
import cloud.xcy.workbench.org.vo.OrgVO;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/v1/orgs")
@RequiredArgsConstructor
public class OrgController {

    private final OrgService orgService;

    @GetMapping
    public Result<List<OrgVO>> list() {
        return Result.ok(orgService.list());
    }

    @GetMapping("/current")
    public Result<OrgVO> current() {
        return Result.ok(orgService.current());
    }

    @PostMapping
    public Result<OrgVO> create(@Valid @RequestBody OrgCreateCmd cmd) {
        return Result.ok(orgService.create(cmd));
    }

    @PatchMapping("/{id}")
    public Result<OrgVO> update(@PathVariable Long id, @Valid @RequestBody OrgUpdateCmd cmd) {
        return Result.ok(orgService.update(id, cmd));
    }

    @PostMapping("/{id}/switch")
    public Result<OrgVO> switchTo(@PathVariable Long id) {
        return Result.ok(orgService.switchTo(id));
    }
}
