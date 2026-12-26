package cloud.xcy.workbench.work.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

import java.time.LocalDate;

@Getter
@Setter
@TableName("reports")
@EqualsAndHashCode(callSuper = true)
public class Report extends BaseEntity {

    private Long orgId;
    private Long memberId;
    private String kind;
    private String title;
    private String content;
    private LocalDate reportDate;
}
