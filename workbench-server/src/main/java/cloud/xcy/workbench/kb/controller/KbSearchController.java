package cloud.xcy.workbench.kb.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.kb.dto.SearchCmd;
import cloud.xcy.workbench.kb.service.KbSearchService;
import cloud.xcy.workbench.kb.vo.SearchHitVO;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/v1/kb")
@RequiredArgsConstructor
public class KbSearchController {

    private final KbSearchService searchService;

    @PostMapping("/search")
    public Result<List<SearchHitVO>> search(@Valid @RequestBody SearchCmd cmd) {
        return Result.ok(searchService.search(cmd));
    }
}
