package cloud.xcy.workbench.org.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

@Getter
@Setter
@TableName("orgs")
@EqualsAndHashCode(callSuper = true)
public class Org extends BaseEntity {

    private String name;
    private String kind;
    private String note;
    private Integer sort;
    private Boolean enabled;
    private Long ownerUserId;
}
