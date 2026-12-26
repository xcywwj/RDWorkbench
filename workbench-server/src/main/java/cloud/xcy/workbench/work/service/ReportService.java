package cloud.xcy.workbench.work.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.api.PageResult;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.work.domain.Report;
import cloud.xcy.workbench.work.dto.ReportDtos;
import cloud.xcy.workbench.work.mapper.ReportMapper;
import cloud.xcy.workbench.work.vo.ReportVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.LocalDate;

@Service
@RequiredArgsConstructor
public class ReportService {

    private final ReportMapper reportMapper;
    private final CurrentUser currentUser;

    public PageResult<ReportVO> page(long page, long size, String kind, String keyword) {
        Page<Report> query = new Page<>(Math.max(page, 1), Math.min(Math.max(size, 1), 100));
        LambdaQueryWrapper<Report> wrapper = Wrappers.<Report>lambdaQuery()
                .eq(Report::getOrgId, currentUser.orgId())
                .eq(StringUtils.hasText(kind), Report::getKind, kind)
                .like(StringUtils.hasText(keyword), Report::getTitle, keyword)
                .orderByDesc(Report::getReportDate)
                .orderByDesc(Report::getId);
        return PageResult.of(reportMapper.selectPage(query, wrapper), ReportVO::from);
    }

    public ReportVO get(Long id) {
        return ReportVO.from(require(id));
    }

    @Audit("report.create")
    @Transactional
    public ReportVO create(ReportDtos.Create cmd) {
        Report entity = new Report();
        entity.setOrgId(currentUser.orgId());
        entity.setMemberId(cmd.memberId() == null ? 0L : cmd.memberId());
        entity.setKind(value(cmd.kind()));
        entity.setTitle(cmd.title());
        entity.setContent(value(cmd.content()));
        entity.setReportDate(cmd.reportDate() == null ? LocalDate.now() : cmd.reportDate());
        reportMapper.insert(entity);
        return ReportVO.from(entity);
    }

    @Audit("report.update")
    @Transactional
    public ReportVO update(Long id, ReportDtos.Update cmd) {
        Report entity = require(id);
        if (cmd.memberId() != null) {
            entity.setMemberId(cmd.memberId());
        }
        if (cmd.kind() != null) {
            entity.setKind(cmd.kind());
        }
        if (cmd.title() != null) {
            entity.setTitle(cmd.title());
        }
        if (cmd.content() != null) {
            entity.setContent(cmd.content());
        }
        if (cmd.reportDate() != null) {
            entity.setReportDate(cmd.reportDate());
        }
        reportMapper.updateById(entity);
        return ReportVO.from(reportMapper.selectById(id));
    }

    @Audit("report.delete")
    @Transactional
    public void delete(Long id) {
        require(id);
        reportMapper.deleteById(id);
    }

    private Report require(Long id) {
        Report entity = reportMapper.selectById(id);
        if (entity == null) {
            throw BizException.notFound("汇报");
        }
        if (!entity.getOrgId().equals(currentUser.orgId())) {
            throw new BizException(ErrorCode.FORBIDDEN);
        }
        return entity;
    }

    private static String value(String source) {
        return source == null ? "" : source;
    }
}
