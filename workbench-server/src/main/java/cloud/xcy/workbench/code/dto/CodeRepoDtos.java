package cloud.xcy.workbench.code.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

/**
 * 代码仓库配置的写命令。
 * 更新时字段为 null 表示不改；version 必填，用于乐观锁。
 */
public final class CodeRepoDtos {

    private CodeRepoDtos() {
    }

    public record CreateCmd(
            @NotBlank @Size(max = 200) String name,
            Long projectId,
            @Size(max = 500) String repoUrl,
            @Size(max = 120) String defaultBranch,
            @NotBlank @Size(max = 64) String deviceId,
            @NotBlank @Size(max = 1000) String localPath,
            @Size(max = 1000) String buildCmd) {
    }

    public record UpdateCmd(
            @Size(max = 200) String name,
            Long projectId,
            @Size(max = 500) String repoUrl,
            @Size(max = 120) String defaultBranch,
            @Size(max = 64) String deviceId,
            @Size(max = 1000) String localPath,
            @Size(max = 1000) String buildCmd,
            @NotNull Long version) {
    }

    public record DirCmd(
            @NotBlank @Size(max = 64) String deviceId,
            @NotBlank @Size(max = 1000) String localPath) {
    }
}
