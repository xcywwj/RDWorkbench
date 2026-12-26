package cloud.xcy.workbench.kb.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("kb_chunk")
public class KbChunk {

    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private Long documentId;
    private Long projectId;
    private Integer seq;
    private String content;
    private Integer tokenCount;
    private String metadata;
    /** SQLite BLOB：小端 float32 × 1024（本地单机版由 Lucene 建 HNSW 索引）。 */
    private byte[] embedding;
    private OffsetDateTime createdAt;
}
