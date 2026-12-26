package cloud.xcy.workbench.resume.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("candidate_interview_qa")
public class CandidateInterviewQa {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private Long candidateId;
    private Long jobId;
    private String question;
    private String answer;
    private String hint;
    private Integer sort;
    private OffsetDateTime updatedAt;
}
