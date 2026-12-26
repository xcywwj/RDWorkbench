package cloud.xcy.workbench.resume.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("candidates")
public class Candidate {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private String name;
    private String position;
    private String phone;
    private String email;
    private String source;
    private String status;
    private String years;
    private String expect;
    private Integer rating;
    private String tags;
    private String resumeText;
    private String note;
    private String aiReport;
    private String interviewAt;
    private OffsetDateTime createdAt;
    private OffsetDateTime updatedAt;
}
