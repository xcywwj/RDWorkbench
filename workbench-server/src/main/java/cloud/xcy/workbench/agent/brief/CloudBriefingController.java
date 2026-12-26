package cloud.xcy.workbench.agent.brief;

import cloud.xcy.workbench.common.api.Result;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/agent/briefings")
@RequiredArgsConstructor
public class CloudBriefingController {
    private final CloudBriefingService briefings;

    @PostMapping("/{kind}/run")
    public Result<Long> run(@PathVariable String kind) {
        return Result.ok(briefings.runNow(kind));
    }
}
