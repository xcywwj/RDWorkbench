package cloud.xcy.workbench.kb.controller;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.kb.dto.KbDocumentDtos;
import cloud.xcy.workbench.kb.service.KbDocumentService;
import cloud.xcy.workbench.kb.vo.KbDocumentVO;
import cloud.xcy.workbench.kb.vo.KbStatsVO;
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
@RequestMapping("/api/v1/kb")
@RequiredArgsConstructor
public class KbDocumentController {

    private final KbDocumentService documentService;

    @GetMapping("/documents")
    public Result<PageResult<KbDocumentVO>> page(@RequestParam(defaultValue = "1") long page,
                                                 @RequestParam(defaultValue = "20") long size,
                                                 @RequestParam(required = false) String kind,
                                                 @RequestParam(required = false) String keyword,
                                                 @RequestParam(required = false) Long projectId,
                                                 @RequestParam(defaultValue = "true") boolean ownedOnly) {
        return Result.ok(documentService.page(page, size, kind, keyword, projectId, ownedOnly));
    }

    @GetMapping("/documents/{id}")
    public Result<KbDocumentVO> get(@PathVariable Long id) {
        return Result.ok(documentService.get(id));
    }

    @PostMapping("/documents")
    public Result<KbDocumentVO> create(@Valid @RequestBody KbDocumentDtos.Create cmd) {
        return Result.ok(documentService.create(cmd));
    }

    @PostMapping("/documents/upload")
    public Result<KbDocumentVO> upload(@RequestParam("file") org.springframework.web.multipart.MultipartFile file,
                                       @RequestParam(required = false) Long projectId,
                                       @RequestParam(required = false) String kind,
                                       @RequestParam(required = false) String tags) throws java.io.IOException {
        return Result.ok(documentService.upload(file, projectId, kind, tags));
    }

    @PatchMapping("/documents/{id}/project")
    public Result<KbDocumentVO> setProject(@PathVariable Long id,
                                           @RequestBody java.util.Map<String, Long> body) {
        return Result.ok(documentService.setProject(id, body.get("projectId")));
    }

    @PatchMapping("/documents/{id}")
    public Result<KbDocumentVO> update(@PathVariable Long id, @Valid @RequestBody KbDocumentDtos.Update cmd) {
        return Result.ok(documentService.update(id, cmd));
    }

    @DeleteMapping("/documents/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        documentService.delete(id);
        return Result.ok();
    }

    @PostMapping("/documents/{id}/reindex")
    public Result<KbDocumentVO> reindex(@PathVariable Long id) {
        return Result.ok(documentService.reindex(id));
    }

    @PostMapping("/reindex-all")
    public Result<Integer> reindexAll() {
        return Result.ok(documentService.reindexAll());
    }

    @GetMapping("/stats")
    public Result<KbStatsVO> stats() {
        return Result.ok(documentService.stats());
    }
}
