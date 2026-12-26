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
@TableName("projects")
@EqualsAndHashCode(callSuper = true)
public class Project extends BaseEntity {

    private Long orgId;
    private String name;
    private String summary;
    private String status;
    private String owner;
    private Integer progress;
    private LocalDate startDate;
    private LocalDate dueDate;
    private String risk;
    private String repoIds;

    @Version
    private Long version;

    @TableLogic
    private Boolean deleted;
}
