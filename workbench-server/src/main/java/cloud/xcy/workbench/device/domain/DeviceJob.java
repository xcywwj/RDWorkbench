package cloud.xcy.workbench.device.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("device_jobs")
public class DeviceJob {

    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private String deviceId;
    private String tool;
    private String arguments;
    private String status;
    private String result;
    private OffsetDateTime createdAt;
    private OffsetDateTime finishedAt;
}
