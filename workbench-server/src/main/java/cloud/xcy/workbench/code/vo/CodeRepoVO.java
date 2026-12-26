package cloud.xcy.workbench.code.vo;

import cloud.xcy.workbench.code.domain.CodeRepo;
import cloud.xcy.workbench.code.domain.CodeRepoDir;

import java.time.OffsetDateTime;
import java.util.List;

/**
 * 仓库配置 + 最近一次同步/构建快照 + 目录档案历史。
 */
public record CodeRepoVO(
        Long id,
        Long orgId,
        Long projectId,
        String name,
        String repoUrl,
        String defaultBranch,
        String deviceId,
        String localPath,
        String buildCmd,
        String status,
        String branch,
        String headSha,
        String headSubject,
        Integer dirtyCount,
        Integer ahead,
        Integer behind,
        OffsetDateTime lastSyncAt,
        String lastSyncMessage,
        OffsetDateTime lastBuildAt,
        Boolean lastBuildOk,
        String lastBuildMessage,
        String lastBuildOutput,
        String ideUrl,
        OffsetDateTime ideUpdatedAt,
        Long version,
        OffsetDateTime createdAt,
        OffsetDateTime updatedAt,
        List<DirVO> dirHistory) {

    public record DirVO(Long id, String deviceId, String path, Boolean active,
                        OffsetDateTime addedAt, OffsetDateTime retiredAt) {
        public static DirVO from(CodeRepoDir d) {
            return new DirVO(d.getId(), d.getDeviceId(), d.getPath(), d.getActive(),
                    d.getAddedAt(), d.getRetiredAt());
        }
    }

    public static CodeRepoVO from(CodeRepo r) {
        return from(r, List.of());
    }

    public static CodeRepoVO from(CodeRepo r, List<CodeRepoDir> dirs) {
        return new CodeRepoVO(
                r.getId(), r.getOrgId(), r.getProjectId(), r.getName(), r.getRepoUrl(),
                r.getDefaultBranch(), r.getDeviceId(), r.getLocalPath(), r.getBuildCmd(),
                r.getStatus(), r.getBranch(), r.getHeadSha(), r.getHeadSubject(),
                r.getDirtyCount(), r.getAhead(), r.getBehind(),
                r.getLastSyncAt(), r.getLastSyncMessage(),
                r.getLastBuildAt(), r.getLastBuildOk(), r.getLastBuildMessage(), r.getLastBuildOutput(),
                r.getIdeUrl(), r.getIdeUpdatedAt(),
                r.getVersion(), r.getCreatedAt(), r.getUpdatedAt(),
                dirs == null ? List.of() : dirs.stream().map(DirVO::from).toList());
    }
}
