package cloud.xcy.workbench.setting.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("sys_setting")
public class SysSetting {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private String scope;
    private String skey;
    private String svalue;
    private OffsetDateTime updatedAt;
}
