package cloud.xcy.workbench.work.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("events")
@EqualsAndHashCode(callSuper = true)
public class WorkEvent extends BaseEntity {

    private Long orgId;
    private String title;
    private OffsetDateTime startAt;
    private OffsetDateTime endAt;
    private String type;
    private String note;
}
