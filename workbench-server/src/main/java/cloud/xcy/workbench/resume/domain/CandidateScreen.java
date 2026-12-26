package cloud.xcy.workbench.resume.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("candidate_screens")
public class CandidateScreen {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private Long candidateId;
    private Long jobId;
    private String report;
    private Integer score;
    private String verdict;
    private String interviewReport;
    private OffsetDateTime updatedAt;
}
