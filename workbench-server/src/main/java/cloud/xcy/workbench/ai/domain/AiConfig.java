package cloud.xcy.workbench.ai.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("ai_config")
public class AiConfig {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private String baseUrl;
    private String model;
    private String apiKeyEnc;
    private Integer enabled;
    private OffsetDateTime updatedAt;
}
