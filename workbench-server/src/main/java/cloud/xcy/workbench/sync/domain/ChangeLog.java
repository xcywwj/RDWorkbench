package cloud.xcy.workbench.sync.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("change_log")
public class ChangeLog {

    @TableId(value = "seq", type = IdType.AUTO)
    private Long seq;
    private Long orgId;
    private String entity;
    private Long entityId;
    private String op;
    private Long version;
    private OffsetDateTime createdAt;
}
