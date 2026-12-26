package cloud.xcy.workbench.agent.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("ai_runs")
public class AiRun {

    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private Long sessionId;
    private String model;
    private Integer promptTokens;
    private Integer completionTokens;
    private Long durationMs;
    private String status;
    private String error;
    private OffsetDateTime createdAt;
}
