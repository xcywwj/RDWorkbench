package cloud.xcy.workbench.resume.controller;

import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.resume.dto.ResumeDtos;
import cloud.xcy.workbench.resume.service.ResumeService;
import cloud.xcy.workbench.resume.vo.CandidateVO;
import cloud.xcy.workbench.resume.vo.JobVO;
import cloud.xcy.workbench.resume.vo.QaVO;
import cloud.xcy.workbench.resume.vo.ScreenVO;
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

@RestController
@RequestMapping("/api/v1/resume")
@RequiredArgsConstructor
public class ResumeController {

    private final ResumeService resumeService;

    @GetMapping("/candidates")
    public Result<PageResult<CandidateVO>> page(@RequestParam(defaultValue = "1") long page,
                                                @RequestParam(defaultValue = "50") long size,
                                                @RequestParam(required = false) String keyword,
                                                @RequestParam(required = false) String status) {
        return Result.ok(resumeService.page(page, size, keyword, status));
    }

    @GetMapping("/candidates/{id}")
    public Result<CandidateVO> get(@PathVariable Long id) {
        return Result.ok(resumeService.get(id));
    }

    @PostMapping("/candidates")
    public Result<CandidateVO> create(@RequestBody ResumeDtos.CandidateCmd cmd) {
        return Result.ok(resumeService.create(cmd));
    }

    @PatchMapping("/candidates/{id}")
    public Result<CandidateVO> update(@PathVariable Long id, @RequestBody ResumeDtos.CandidateCmd cmd) {
        return Result.ok(resumeService.update(id, cmd));
    }

    @DeleteMapping("/candidates/{id}")
    public Result<Void> delete(@PathVariable Long id) {
        resumeService.delete(id);
        return Result.ok();
    }

    @PostMapping("/candidates/bulk")
    public Result<ResumeDtos.BulkResult> bulk(@RequestBody List<ResumeDtos.CandidateImport> rows) {
        return Result.ok(resumeService.bulkCandidates(rows));
    }

    @PostMapping("/qa/bulk")
    public Result<Integer> bulkQa(@RequestBody List<ResumeDtos.QaImport> rows) {
        return Result.ok(resumeService.bulkQa(rows));
    }

    @PostMapping("/files/bulk")
    public Result<Integer> bulkFiles(@RequestBody List<ResumeDtos.FileImport> rows) {
        return Result.ok(resumeService.bulkFiles(rows));
    }

    @GetMapping("/screens")
    public Result<List<ScreenVO>> screens(@RequestParam(required = false) Long candidateId) {
        return Result.ok(resumeService.screens(candidateId));
    }

    @GetMapping("/qa")
    public Result<List<QaVO>> qa(@RequestParam(required = false) Long candidateId) {
        return Result.ok(resumeService.qa(candidateId));
    }

    @GetMapping("/jobs")
    public Result<PageResult<JobVO>> jobs(@RequestParam(defaultValue = "1") long page,
                                          @RequestParam(defaultValue = "50") long size) {
        return Result.ok(resumeService.jobs(page, size));
    }

    @PostMapping("/jobs")
    public Result<JobVO> createJob(@RequestBody ResumeDtos.JobCmd cmd) {
        return Result.ok(resumeService.createJob(cmd));
    }

    @PatchMapping("/jobs/{id}")
    public Result<JobVO> updateJob(@PathVariable Long id, @RequestBody ResumeDtos.JobCmd cmd) {
        return Result.ok(resumeService.updateJob(id, cmd));
    }

    @DeleteMapping("/jobs/{id}")
    public Result<Void> deleteJob(@PathVariable Long id) {
        resumeService.deleteJob(id);
        return Result.ok();
    }

    @PostMapping("/jobs/bulk")
    public Result<Integer> bulkJobs(@RequestBody List<ResumeDtos.JobCmd> rows) {
        return Result.ok(resumeService.bulkJobs(rows));
    }
}
