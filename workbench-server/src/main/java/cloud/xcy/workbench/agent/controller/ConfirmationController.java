package cloud.xcy.workbench.agent.controller;

import cloud.xcy.workbench.agent.dto.ConfirmCmd;
import cloud.xcy.workbench.agent.service.ConfirmationService;
import cloud.xcy.workbench.agent.vo.ConfirmationVO;
import cloud.xcy.workbench.common.api.Result;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/v1/agent/confirmations")
@RequiredArgsConstructor
public class ConfirmationController {

    private final ConfirmationService confirmationService;

    @GetMapping
    public Result<List<ConfirmationVO>> list(@RequestParam(required = false) Long sessionId,
                                             @RequestParam(required = false) String status) {
        return Result.ok(confirmationService.list(sessionId, status));
    }

    @PostMapping("/{id}/decide")
    public Result<ConfirmationVO> decide(@PathVariable Long id, @Valid @RequestBody ConfirmCmd cmd) {
        return Result.ok(confirmationService.decide(id, cmd));
    }
}
