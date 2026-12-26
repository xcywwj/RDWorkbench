package cloud.xcy.workbench.resume.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("jobs")
public class Job {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private String title;
    private String dept;
    private String level;
    private Integer headcount;
    private String location;
    private String salary;
    private String status;
    private String jd;
    private OffsetDateTime createdAt;
    private OffsetDateTime updatedAt;
}
