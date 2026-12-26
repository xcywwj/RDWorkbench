package cloud.xcy.workbench.skill.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.skill.domain.Skill;
import cloud.xcy.workbench.skill.service.SkillService;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/v1/skills")
@RequiredArgsConstructor
public class SkillController {

    private final SkillService skillService;

    @GetMapping
    public Result<List<Skill>> list() {
        return Result.ok(skillService.list());
    }

    @PostMapping
    public Result<Skill> create(@RequestBody SkillService.Cmd cmd) {
        return Result.ok(skillService.save(null, cmd));
    }

    @PatchMapping("/{id}")
    public Result<Skill> update(@PathVariable Long id, @RequestBody SkillService.Cmd cmd) {
        return Result.ok(skillService.save(id, cmd));
    }

    @DeleteMapping("/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        skillService.delete(id);
        return Result.ok();
    }
}
