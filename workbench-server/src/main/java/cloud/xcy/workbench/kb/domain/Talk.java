package cloud.xcy.workbench.kb.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

import java.time.LocalDate;

@Getter
@Setter
@TableName("talks")
@EqualsAndHashCode(callSuper = true)
public class Talk extends BaseEntity {

    private Long orgId;
    private Long memberId;
    private String title;
    private String content;
    private LocalDate talkDate;
}
