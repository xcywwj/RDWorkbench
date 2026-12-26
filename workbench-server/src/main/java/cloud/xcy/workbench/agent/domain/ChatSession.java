package cloud.xcy.workbench.agent.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

@Getter
@Setter
@TableName("chat_sessions")
@EqualsAndHashCode(callSuper = true)
public class ChatSession extends BaseEntity {

    private Long orgId;
    private Long userId;
    private String title;
    /** chat=用户对话；archive=晨报/工作总结归档，不参与上下文压缩。 */
    private String kind;
    /** 更早对话的压缩摘要（Hermes 式 compaction）。 */
    private String summary;
    /** 已压缩到的消息 id；0 表示还没压缩过。 */
    private Long summaryUptoId;
}
