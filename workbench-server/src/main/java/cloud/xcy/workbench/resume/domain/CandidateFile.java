package cloud.xcy.workbench.resume.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("candidate_files")
public class CandidateFile {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private Long candidateId;
    private String fileName;
    private String relPath;
    private String kind;
    private Long size;
    private OffsetDateTime createdAt;
}
