package cloud.xcy.workbench.skill.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("skill")
public class Skill {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private String slug;
    private String name;
    private String summary;
    private String whenToUse;
    private String steps;
    private String source;
    private Integer enabled;
    private Integer uses;
    private String scope;
    private String tools;
    private Integer allowLocal;
    private String template;
    private OffsetDateTime createdAt;
    private OffsetDateTime updatedAt;
}
