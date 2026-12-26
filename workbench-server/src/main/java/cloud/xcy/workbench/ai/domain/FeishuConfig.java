package cloud.xcy.workbench.ai.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("feishu_config")
public class FeishuConfig {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private String appId;
    private String appSecretEnc;
    private String chatMap;
    private Integer enabled;
    private OffsetDateTime updatedAt;
}
