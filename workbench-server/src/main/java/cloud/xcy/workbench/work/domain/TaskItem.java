package cloud.xcy.workbench.work.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableLogic;
import com.baomidou.mybatisplus.annotation.TableName;
import com.baomidou.mybatisplus.annotation.Version;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

import java.time.LocalDate;

@Getter
@Setter
@TableName("tasks")
@EqualsAndHashCode(callSuper = true)
public class TaskItem extends BaseEntity {

    private Long orgId;
    private Long projectId;
    private String title;
    private String detail;
    private String assignee;
    private String status;
    private String priority;
    private LocalDate dueDate;
    private Integer sort;

    @Version
    private Long version;

    @TableLogic
    private Boolean deleted;
}
