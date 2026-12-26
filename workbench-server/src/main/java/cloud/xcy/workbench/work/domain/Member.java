package cloud.xcy.workbench.work.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

@Getter
@Setter
@TableName("members")
@EqualsAndHashCode(callSuper = true)
public class Member extends BaseEntity {

    private Long orgId;
    private String name;
    private String role;
    private String email;
    private String status;
    private Integer load;
    private String note;
}
