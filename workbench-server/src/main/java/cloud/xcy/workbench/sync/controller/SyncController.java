package cloud.xcy.workbench.sync.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.sync.service.ChangeLogService;
import cloud.xcy.workbench.sync.vo.SyncChangesVO;
import lombok.RequiredArgsConstructor;
import org.springframework.util.StringUtils;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.Arrays;
import java.util.List;

@RestController
@RequestMapping("/api/v1/sync")
@RequiredArgsConstructor
public class SyncController {

    private final ChangeLogService changeLogService;

    @GetMapping("/changes")
    public Result<SyncChangesVO> changes(@RequestParam(defaultValue = "0") long since,
                                         @RequestParam(required = false) String entities,
                                         @RequestParam(defaultValue = "200") int limit) {
        List<String> filters = StringUtils.hasText(entities)
                ? Arrays.stream(entities.split(",")).map(String::trim).filter(StringUtils::hasText).toList()
                : List.of();
        return Result.ok(changeLogService.changes(since, filters, limit));
    }
}
