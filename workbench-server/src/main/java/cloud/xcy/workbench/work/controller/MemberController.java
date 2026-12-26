package cloud.xcy.workbench.work.controller;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.work.dto.MemberDtos;
import cloud.xcy.workbench.work.service.MemberService;
import cloud.xcy.workbench.work.vo.MemberVO;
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
@RequestMapping("/api/v1/work/members")
@RequiredArgsConstructor
public class MemberController {

    private final MemberService memberService;

    @GetMapping
    public Result<PageResult<MemberVO>> page(@RequestParam(defaultValue = "1") long page,
                                             @RequestParam(defaultValue = "20") long size,
                                             @RequestParam(required = false) String keyword,
                                             @RequestParam(required = false) String status) {
        return Result.ok(memberService.page(page, size, keyword, status));
    }

    @GetMapping("/{id}")
    public Result<MemberVO> get(@PathVariable Long id) {
        return Result.ok(memberService.get(id));
    }

    @PostMapping
    public Result<MemberVO> create(@Valid @RequestBody MemberDtos.Create cmd) {
        return Result.ok(memberService.create(cmd));
    }

    @PatchMapping("/{id}")
    public Result<MemberVO> update(@PathVariable Long id, @Valid @RequestBody MemberDtos.Update cmd) {
        return Result.ok(memberService.update(id, cmd));
    }

    @DeleteMapping("/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        memberService.delete(id);
        return Result.ok();
    }
}
