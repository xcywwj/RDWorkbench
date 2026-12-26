package cloud.xcy.workbench.device.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("devices")
public class Device {

    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    /** 首次注册的账号；用于阻止其他账号按 deviceId 抢占设备。 */
    private Long ownerUserId;
    private String deviceId;
    private String name;
    private String clientType;
    private String capabilities;
    private Integer status;
    private OffsetDateTime lastSeen;
    private OffsetDateTime createdAt;
}
