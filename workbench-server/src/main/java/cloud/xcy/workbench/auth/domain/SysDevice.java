package cloud.xcy.workbench.auth.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("sys_device")
public class SysDevice {

    @TableId(type = IdType.AUTO)
    private Long id;
    private Long userId;
    private String clientType;
    private String deviceName;
    private OffsetDateTime lastSeen;
    private Integer status;
    private OffsetDateTime createdAt;
}
