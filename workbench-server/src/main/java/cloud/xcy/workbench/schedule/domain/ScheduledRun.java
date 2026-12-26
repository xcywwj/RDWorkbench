package cloud.xcy.workbench.schedule.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("scheduled_run")
public class ScheduledRun {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long jobId;
    private Long orgId;
    private String status;
    private String message;
    private OffsetDateTime startedAt;
    private OffsetDateTime finishedAt;
}
