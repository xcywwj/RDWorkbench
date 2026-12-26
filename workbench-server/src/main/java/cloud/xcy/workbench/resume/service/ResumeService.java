package cloud.xcy.workbench.resume.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.resume.domain.Candidate;
import cloud.xcy.workbench.resume.domain.CandidateFile;
import cloud.xcy.workbench.resume.domain.CandidateInterviewQa;
import cloud.xcy.workbench.resume.domain.CandidateScreen;
import cloud.xcy.workbench.resume.domain.Job;
import cloud.xcy.workbench.resume.dto.ResumeDtos;
import cloud.xcy.workbench.resume.mapper.CandidateFileMapper;
import cloud.xcy.workbench.resume.mapper.CandidateInterviewQaMapper;
import cloud.xcy.workbench.resume.mapper.CandidateMapper;
import cloud.xcy.workbench.resume.mapper.CandidateScreenMapper;
import cloud.xcy.workbench.resume.mapper.JobMapper;
import cloud.xcy.workbench.resume.vo.CandidateVO;
import cloud.xcy.workbench.resume.vo.JobVO;
import cloud.xcy.workbench.resume.vo.QaVO;
import cloud.xcy.workbench.resume.vo.ScreenVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.OffsetDateTime;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

@Service
@RequiredArgsConstructor
public class ResumeService {

    private final CandidateMapper candidateMapper;
    private final JobMapper jobMapper;
    private final CandidateScreenMapper screenMapper;
    private final CandidateInterviewQaMapper qaMapper;
    private final CandidateFileMapper fileMapper;
    private final CurrentUser currentUser;

    // ---------- candidates ----------

    public PageResult<CandidateVO> page(long page, long size, String keyword, String status) {
        Page<Candidate> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 200));
        LambdaQueryWrapper<Candidate> wrapper = Wrappers.<Candidate>lambdaQuery()
                .eq(Candidate::getOrgId, currentUser.orgId())
                .eq(StringUtils.hasText(status), Candidate::getStatus, status)
                .and(StringUtils.hasText(keyword), w -> w
                        .like(Candidate::getName, keyword)
                        .or().like(Candidate::getPosition, keyword)
                        .or().like(Candidate::getEmail, keyword))
                .orderByDesc(Candidate::getUpdatedAt);
        return PageResult.of(candidateMapper.selectPage(query, wrapper), CandidateVO::from);
    }

    public CandidateVO get(Long id) {
        return CandidateVO.from(require(id));
    }

    @Transactional
    public CandidateVO create(ResumeDtos.CandidateCmd cmd) {
        Candidate c = new Candidate();
        c.setOrgId(currentUser.orgId());
        apply(c, cmd);
        c.setCreatedAt(OffsetDateTime.now());
        c.setUpdatedAt(OffsetDateTime.now());
        candidateMapper.insert(c);
        return CandidateVO.from(c);
    }

    @Transactional
    public CandidateVO update(Long id, ResumeDtos.CandidateCmd cmd) {
        Candidate c = require(id);
        apply(c, cmd);
        c.setUpdatedAt(OffsetDateTime.now());
        candidateMapper.updateById(c);
        return CandidateVO.from(candidateMapper.selectById(id));
    }

    @Transactional
    public void delete(Long id) {
        require(id);
        candidateMapper.deleteById(id);
        qaMapper.delete(Wrappers.<CandidateInterviewQa>lambdaQuery()
                .eq(CandidateInterviewQa::getCandidateId, id));
        fileMapper.delete(Wrappers.<CandidateFile>lambdaQuery()
                .eq(CandidateFile::getCandidateId, id));
    }

    @Transactional
    public ResumeDtos.BulkResult bulkCandidates(List<ResumeDtos.CandidateImport> rows) {
        Map<Long, Long> idMap = new HashMap<>();
        for (ResumeDtos.CandidateImport r : rows) {
            Candidate c = new Candidate();
            c.setOrgId(currentUser.orgId());
            c.setName(nvl(r.name()));
            c.setPosition(nvl(r.position()));
            c.setPhone(nvl(r.phone()));
            c.setEmail(nvl(r.email()));
            c.setSource(nvl(r.source()));
            c.setStatus(StringUtils.hasText(r.status()) ? r.status() : "待筛选");
            c.setYears(nvl(r.years()));
            c.setExpect(nvl(r.expect()));
            c.setRating(r.rating() == null ? 0 : r.rating());
            c.setTags(nvl(r.tags()));
            c.setResumeText(nvl(r.resumeText()));
            c.setNote(nvl(r.note()));
            c.setAiReport(nvl(r.aiReport()));
            c.setInterviewAt(nvl(r.interviewAt()));
            c.setCreatedAt(OffsetDateTime.now());
            c.setUpdatedAt(OffsetDateTime.now());
            candidateMapper.insert(c);
            if (r.clientId() != null) {
                idMap.put(r.clientId(), c.getId());
            }
        }
        return new ResumeDtos.BulkResult(rows.size(), idMap);
    }

    @Transactional
    public int bulkQa(List<ResumeDtos.QaImport> rows) {
        for (ResumeDtos.QaImport r : rows) {
            CandidateInterviewQa q = new CandidateInterviewQa();
            q.setOrgId(currentUser.orgId());
            q.setCandidateId(r.clientCandidateId());
            q.setJobId(r.jobId() == null ? 0L : r.jobId());
            q.setQuestion(nvl(r.question()));
            q.setAnswer(nvl(r.answer()));
            q.setHint(nvl(r.hint()));
            q.setSort(r.sort() == null ? 0 : r.sort());
            q.setUpdatedAt(OffsetDateTime.now());
            qaMapper.insert(q);
        }
        return rows.size();
    }

    @Transactional
    public int bulkFiles(List<ResumeDtos.FileImport> rows) {
        for (ResumeDtos.FileImport r : rows) {
            CandidateFile f = new CandidateFile();
            f.setOrgId(currentUser.orgId());
            f.setCandidateId(r.clientCandidateId());
            f.setFileName(nvl(r.fileName()));
            f.setRelPath(nvl(r.relPath()));
            f.setKind(nvl(r.kind()));
            f.setSize(r.size() == null ? 0L : r.size());
            f.setCreatedAt(OffsetDateTime.now());
            fileMapper.insert(f);
        }
        return rows.size();
    }

    public List<ScreenVO> screens(Long candidateId) {
        return screenMapper.selectList(Wrappers.<CandidateScreen>lambdaQuery()
                        .eq(CandidateScreen::getOrgId, currentUser.orgId())
                        .eq(candidateId != null, CandidateScreen::getCandidateId, candidateId))
                .stream().map(ScreenVO::from).toList();
    }

    public List<QaVO> qa(Long candidateId) {
        return qaMapper.selectList(Wrappers.<CandidateInterviewQa>lambdaQuery()
                        .eq(CandidateInterviewQa::getOrgId, currentUser.orgId())
                        .eq(candidateId != null, CandidateInterviewQa::getCandidateId, candidateId)
                        .orderByAsc(CandidateInterviewQa::getSort))
                .stream().map(QaVO::from).toList();
    }

    // ---------- jobs ----------

    public PageResult<JobVO> jobs(long page, long size) {
        Page<Job> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 200));
        return PageResult.of(jobMapper.selectPage(query, Wrappers.<Job>lambdaQuery()
                .eq(Job::getOrgId, currentUser.orgId())
                .orderByDesc(Job::getUpdatedAt)), JobVO::from);
    }

    @Transactional
    public JobVO createJob(ResumeDtos.JobCmd cmd) {
        Job j = new Job();
        j.setOrgId(currentUser.orgId());
        applyJob(j, cmd);
        j.setCreatedAt(OffsetDateTime.now());
        j.setUpdatedAt(OffsetDateTime.now());
        jobMapper.insert(j);
        return JobVO.from(j);
    }

    @Transactional
    public JobVO updateJob(Long id, ResumeDtos.JobCmd cmd) {
        Job j = jobMapper.selectById(id);
        if (j == null || !j.getOrgId().equals(currentUser.orgId())) {
            throw BizException.notFound("岗位");
        }
        applyJob(j, cmd);
        j.setUpdatedAt(OffsetDateTime.now());
        jobMapper.updateById(j);
        return JobVO.from(jobMapper.selectById(id));
    }

    @Transactional
    public void deleteJob(Long id) {
        Job j = jobMapper.selectById(id);
        if (j == null || !j.getOrgId().equals(currentUser.orgId())) {
            throw BizException.notFound("岗位");
        }
        jobMapper.deleteById(id);
    }

    @Transactional
    public int bulkJobs(List<ResumeDtos.JobCmd> rows) {
        for (ResumeDtos.JobCmd r : rows) {
            Job j = new Job();
            j.setOrgId(currentUser.orgId());
            applyJob(j, r);
            j.setCreatedAt(OffsetDateTime.now());
            j.setUpdatedAt(OffsetDateTime.now());
            jobMapper.insert(j);
        }
        return rows.size();
    }

    // ---------- helpers ----------

    private Candidate require(Long id) {
        Candidate c = candidateMapper.selectById(id);
        if (c == null) {
            throw BizException.notFound("候选人");
        }
        if (!c.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return c;
    }

    private void apply(Candidate c, ResumeDtos.CandidateCmd cmd) {
        if (cmd.name() != null) c.setName(cmd.name());
        if (cmd.position() != null) c.setPosition(cmd.position());
        if (cmd.phone() != null) c.setPhone(cmd.phone());
        if (cmd.email() != null) c.setEmail(cmd.email());
        if (cmd.source() != null) c.setSource(cmd.source());
        if (cmd.status() != null) c.setStatus(cmd.status());
        if (cmd.years() != null) c.setYears(cmd.years());
        if (cmd.expect() != null) c.setExpect(cmd.expect());
        if (cmd.rating() != null) c.setRating(cmd.rating());
        if (cmd.tags() != null) c.setTags(cmd.tags());
        if (cmd.resumeText() != null) c.setResumeText(cmd.resumeText());
        if (cmd.note() != null) c.setNote(cmd.note());
        if (cmd.aiReport() != null) c.setAiReport(cmd.aiReport());
        if (cmd.interviewAt() != null) c.setInterviewAt(cmd.interviewAt());
    }

    private void applyJob(Job j, ResumeDtos.JobCmd cmd) {
        if (cmd.title() != null) j.setTitle(cmd.title());
        if (cmd.dept() != null) j.setDept(cmd.dept());
        if (cmd.level() != null) j.setLevel(cmd.level());
        if (cmd.headcount() != null) j.setHeadcount(cmd.headcount());
        if (cmd.location() != null) j.setLocation(cmd.location());
        if (cmd.salary() != null) j.setSalary(cmd.salary());
        if (cmd.status() != null) j.setStatus(cmd.status());
        if (cmd.jd() != null) j.setJd(cmd.jd());
    }

    private static String nvl(String v) {
        return v == null ? "" : v;
    }
}
