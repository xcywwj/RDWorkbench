package cloud.xcy.workbench.work.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

import java.time.LocalDate;

@Getter
@Setter
@TableName("meetings")
@EqualsAndHashCode(callSuper = true)
public class Meeting extends BaseEntity {

    private Long orgId;
    private String title;
    private LocalDate meetDate;
    private String attendees;
    private String minutes;
}
