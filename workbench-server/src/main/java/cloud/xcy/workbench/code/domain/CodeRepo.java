package cloud.xcy.workbench.code.domain;

import cloud.xcy.workbench.common.domain.BaseEntity;
import com.baomidou.mybatisplus.annotation.TableName;
import com.baomidou.mybatisplus.annotation.Version;
import lombok.EqualsAndHashCode;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

/**
 * 代码仓库配置 + 最近一次同步/构建快照。
 *
 * <p>服务端不访问本地文件系统：git/编译由 deviceId 对应的本机执行器完成，
 * 结果经 /ws/device 回传后写入这里。</p>
 */
@Getter
@Setter
@TableName("code_repo")
@EqualsAndHashCode(callSuper = true)
public class CodeRepo extends BaseEntity {

    private Long orgId;
    private Long projectId;
    private String name;
    private String repoUrl;
    private String defaultBranch;
    private String deviceId;
    private String localPath;
    private String buildCmd;

    /** unknown / ok / missing / error */
    private String status;
    private String branch;
    private String headSha;
    private String headSubject;
    private Integer dirtyCount;
    private Integer ahead;
    private Integer behind;
    private OffsetDateTime lastSyncAt;
    private String lastSyncMessage;
    private OffsetDateTime lastBuildAt;
    private Boolean lastBuildOk;
    private String lastBuildMessage;
    private String lastBuildOutput;
    private String ideUrl;
    private OffsetDateTime ideUpdatedAt;

    @Version
    private Long version;

    private Long createdBy;
}
