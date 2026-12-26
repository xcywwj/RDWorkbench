package cloud.xcy.workbench.work.vo;

import cloud.xcy.workbench.work.domain.TaskItem;

import java.time.LocalDate;
import java.time.OffsetDateTime;

public record TaskVO(Long id, Long projectId, String title, String detail, String assignee, String status,
                     String priority, LocalDate dueDate, Integer sort, OffsetDateTime updatedAt, Long version) {

    public static TaskVO from(TaskItem entity) {
        return new TaskVO(entity.getId(), entity.getProjectId(), entity.getTitle(), entity.getDetail(),
                entity.getAssignee(), entity.getStatus(), entity.getPriority(), entity.getDueDate(),
                entity.getSort(), entity.getUpdatedAt(), entity.getVersion());
    }
}
