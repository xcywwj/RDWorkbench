package cloud.xcy.workbench.agent.brief;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("brief_archive")
public class BriefArchive {

    @TableId(type = IdType.INPUT)
    private Long reportId;
    private Long orgId;
    private Long sessionId;
    private Long messageId;
    private OffsetDateTime createdAt;
}
