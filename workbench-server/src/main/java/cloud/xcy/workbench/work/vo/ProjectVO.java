package cloud.xcy.workbench.work.vo;

import cloud.xcy.workbench.work.domain.Project;

import java.time.LocalDate;
import java.time.OffsetDateTime;

public record ProjectVO(Long id, String name, String summary, String status, String owner, Integer progress,
                        LocalDate startDate, LocalDate dueDate, String risk, String repoIds,
                        OffsetDateTime updatedAt, Long version) {

    public static ProjectVO from(Project entity) {
        return new ProjectVO(entity.getId(), entity.getName(), entity.getSummary(), entity.getStatus(),
                entity.getOwner(), entity.getProgress(), entity.getStartDate(), entity.getDueDate(),
                entity.getRisk(), entity.getRepoIds(), entity.getUpdatedAt(), entity.getVersion());
    }
}
