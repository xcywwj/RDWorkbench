package cloud.xcy.workbench.kb.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableLogic;
import com.baomidou.mybatisplus.annotation.TableName;
import com.baomidou.mybatisplus.annotation.Version;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

@Getter
@Setter
@TableName("kb_document")
@EqualsAndHashCode(callSuper = true)
public class KbDocument extends BaseEntity {

    private Long orgId;
    private String title;
    private String kind;
    private String tags;
    private String content;
    private String sourceType;
    private Long sourceId;
    private Long projectId;
    private String fileName;
    private String filePath;
    private Long fileSize;
    private String mime;
    private Integer status;

    @Version
    private Long version;

    @TableLogic
    private Boolean deleted;
}
