package cloud.xcy.workbench.work.vo;

import cloud.xcy.workbench.work.domain.Report;

import java.time.LocalDate;
import java.time.OffsetDateTime;

public record ReportVO(Long id, Long memberId, String kind, String title, String content,
                       LocalDate reportDate, OffsetDateTime updatedAt) {

    public static ReportVO from(Report entity) {
        return new ReportVO(entity.getId(), entity.getMemberId(), entity.getKind(), entity.getTitle(),
                entity.getContent(), entity.getReportDate(), entity.getUpdatedAt());
    }
}
