package cloud.xcy.workbench.agent.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("agent_confirmations")
public class AgentConfirmation {

    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    /** 发起该确认的账号；同组织其他成员不得代批。 */
    private Long userId;
    private Long sessionId;
    private String toolName;
    private String arguments;
    private String status;
    private String result;
    /** 回执指向的业务对象类型（如 task）；空串表示无链接。 */
    private String resultRef;
    /** 回执指向的业务对象 id。 */
    private Long resultId;
    private OffsetDateTime createdAt;
    private OffsetDateTime decidedAt;
}
