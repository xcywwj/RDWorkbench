package cloud.xcy.workbench.code.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

/**
 * 仓库目录档案。换目录时新增一条 active 记录，旧记录置 active=false 保留历史。
 */
@Getter
@Setter
@TableName("code_repo_dir")
public class CodeRepoDir {

    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private Long repoId;
    private String deviceId;
    private String path;
    private Boolean active;
    private OffsetDateTime addedAt;
    private OffsetDateTime retiredAt;
}
