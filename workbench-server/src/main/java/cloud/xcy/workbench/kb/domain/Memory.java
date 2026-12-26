package cloud.xcy.workbench.kb.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("memories")
@EqualsAndHashCode(callSuper = true)
public class Memory extends BaseEntity {

    private Long orgId;
    private String kind;
    private String content;
    private String source;
    /** 来源类型：manual / agent / auto-chat / feedback；配合 sourceId 可追溯到会话/对象。 */
    private String sourceType;
    private Long sourceId;
    private Float confidence;
    private OffsetDateTime expiresAt;
    private OffsetDateTime lastUsedAt;
    private Integer useCount;
    /** SQLite BLOB：小端 float32 × 1024（本地单机版用 Java 内存余弦召回）。 */
    private byte[] embedding;
}
