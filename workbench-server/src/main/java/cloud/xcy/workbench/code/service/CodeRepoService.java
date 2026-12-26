package cloud.xcy.workbench.code.service;

import cloud.xcy.workbench.code.domain.CodeRepo;
import cloud.xcy.workbench.code.domain.CodeRepoDir;
import cloud.xcy.workbench.code.dto.CodeRepoDtos;
import cloud.xcy.workbench.code.mapper.CodeRepoDirMapper;
import cloud.xcy.workbench.code.mapper.CodeRepoMapper;
import cloud.xcy.workbench.code.vo.CodeDispatchVO;
import cloud.xcy.workbench.code.vo.CodeRepoVO;
import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.audit.Audit;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.device.dto.ExecCmd;
import cloud.xcy.workbench.device.service.DeviceJobCompleted;
import cloud.xcy.workbench.device.service.DeviceService;
import cloud.xcy.workbench.device.vo.DeviceJobVO;
import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.context.event.EventListener;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.OffsetDateTime;
import java.util.Comparator;
import java.util.List;
import java.util.Optional;

/**
 * 代码工作区：服务端只保存 Git 配置/目录档案与执行结果，实际 git/编译/IDE 启动由本机执行器完成。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class CodeRepoService {

    private static final int BUILD_TIMEOUT_SEC = 600;
    private static final int MAX_MESSAGE = 2000;
    private static final int MAX_BUILD_OUTPUT = 16000;

    private final CodeRepoMapper repoMapper;
    private final CodeRepoDirMapper dirMapper;
    private final DeviceService deviceService;
    private final CurrentUser currentUser;
    private final ObjectMapper objectMapper;

    // MARK: - 查询

    public List<CodeRepoVO> list(Long projectId) {
        LambdaQueryWrapper<CodeRepo> q = Wrappers.<CodeRepo>lambdaQuery()
                .eq(CodeRepo::getOrgId, currentUser.orgId())
                .eq(projectId != null, CodeRepo::getProjectId, projectId)
                .orderByDesc(CodeRepo::getUpdatedAt);
        List<CodeRepo> repos = repoMapper.selectList(q);
        List<CodeRepoDir> dirs = dirMapper.selectList(Wrappers.<CodeRepoDir>lambdaQuery()
                .eq(CodeRepoDir::getOrgId, currentUser.orgId())
                .orderByDesc(CodeRepoDir::getActive)
                .orderByDesc(CodeRepoDir::getId));
        return repos.stream().map(r -> CodeRepoVO.from(r, dirs.stream()
                .filter(d -> r.getId().equals(d.getRepoId()))
                .sorted(Comparator.comparing(CodeRepoDir::getActive, Comparator.nullsLast(Comparator.reverseOrder())))
                .toList())).toList();
    }

    public CodeRepoVO get(Long id) {
        CodeRepo repo = require(id);
        return CodeRepoVO.from(repo, dirsOf(repo.getId()));
    }

    // MARK: - 配置 CRUD

    @Audit("code.create")
    @Transactional
    public CodeRepoVO create(CodeRepoDtos.CreateCmd cmd) {
        String deviceId = requireDeviceId(cmd.deviceId());
        String path = requireAbsolutePath(cmd.localPath());
        CodeRepo r = new CodeRepo();
        r.setOrgId(currentUser.orgId());
        r.setProjectId(cmd.projectId());
        r.setName(requireName(cmd.name()));
        r.setRepoUrl(nvl(cmd.repoUrl()));
        r.setDefaultBranch(nvl(cmd.defaultBranch()));
        r.setDeviceId(deviceId);
        r.setLocalPath(path);
        r.setBuildCmd(nvl(cmd.buildCmd()).trim());
        r.setStatus("unknown");
        r.setBranch("");
        r.setHeadSha("");
        r.setHeadSubject("");
        r.setDirtyCount(0);
        r.setAhead(0);
        r.setBehind(0);
        r.setLastSyncMessage("");
        r.setLastBuildMessage("");
        r.setLastBuildOutput("");
        r.setIdeUrl("");
        r.setVersion(0L);
        r.setCreatedBy(currentUser.id());
        repoMapper.insert(r);
        insertDir(r, deviceId, path);
        return CodeRepoVO.from(r, dirsOf(r.getId()));
    }

    @Audit("code.update")
    @Transactional
    public CodeRepoVO update(Long id, CodeRepoDtos.UpdateCmd cmd) {
        CodeRepo r = require(id);
        if (cmd.name() != null) {
            r.setName(requireName(cmd.name()));
        }
        if (cmd.projectId() != null) {
            // 0 是「清空归属项目」的哨兵值（JSON null 与「字段未传」无法区分）
            r.setProjectId(cmd.projectId() == 0L ? null : cmd.projectId());
        }
        if (cmd.repoUrl() != null) {
            r.setRepoUrl(cmd.repoUrl().trim());
        }
        if (cmd.defaultBranch() != null) {
            r.setDefaultBranch(cmd.defaultBranch().trim());
        }
        if (cmd.buildCmd() != null) {
            r.setBuildCmd(cmd.buildCmd().trim());
        }
        boolean dirChanged = false;
        String newDevice = cmd.deviceId() == null ? r.getDeviceId() : requireDeviceId(cmd.deviceId());
        String newPath = cmd.localPath() == null ? r.getLocalPath() : requireAbsolutePath(cmd.localPath());
        if (!newDevice.equals(r.getDeviceId()) || !newPath.equals(r.getLocalPath())) {
            r.setDeviceId(newDevice);
            r.setLocalPath(newPath);
            retireActiveDirs(r.getId());
            insertDir(r, newDevice, newPath);
            dirChanged = true;
        }
        if (dirChanged) {
            resetSnapshot(r, "目录已变更，等待同步");
        }
        r.setVersion(cmd.version());
        int rows = repoMapper.updateById(r);
        if (rows == 0) {
            throw new BizException(ErrorCode.CONFLICT);
        }
        return get(id);
    }

    @Audit("code.delete")
    @Transactional
    public void delete(Long id) {
        require(id);
        dirMapper.delete(Wrappers.<CodeRepoDir>lambdaQuery().eq(CodeRepoDir::getRepoId, id));
        repoMapper.deleteById(id);
    }

    // MARK: - 目录换绑

    /**
     * 换目录：把提交的新目录设为活动绑定，旧目录置为历史；随后由前端调用 sync 再同步。
     */
    @Audit("code.addDir")
    @Transactional
    public CodeRepoVO addDir(Long id, CodeRepoDtos.DirCmd cmd) {
        CodeRepo r = require(id);
        String deviceId = requireDeviceId(cmd.deviceId());
        String path = requireAbsolutePath(cmd.localPath());
        retireActiveDirs(r.getId());
        insertDir(r, deviceId, path);
        r.setDeviceId(deviceId);
        r.setLocalPath(path);
        resetSnapshot(r, "已添加新目录，等待同步");
        repoMapper.updateById(r);
        return get(id);
    }

    // MARK: - 下发本机动作

    @Audit("code.sync")
    public CodeDispatchVO sync(Long id) {
        CodeRepo r = require(id);
        String args = json(java.util.Map.of(
                "repoId", r.getId(), "path", r.getLocalPath(), "op", "sync"));
        DeviceJobVO job = deviceService.exec(currentUser.orgId(), r.getDeviceId(),
                new ExecCmd("code.git", args));
        return new CodeDispatchVO(job.id(), get(id));
    }

    @Audit("code.build")
    public CodeDispatchVO build(Long id) {
        CodeRepo r = require(id);
        if (r.getBuildCmd() == null || r.getBuildCmd().isBlank()) {
            throw new BizException(ErrorCode.BAD_REQUEST, "未配置编译命令，请先编辑仓库填写");
        }
        String args = json(java.util.Map.of(
                "repoId", r.getId(), "path", r.getLocalPath(),
                "cmd", r.getBuildCmd(), "timeoutSec", BUILD_TIMEOUT_SEC));
        DeviceJobVO job = deviceService.exec(currentUser.orgId(), r.getDeviceId(),
                new ExecCmd("code.build", args));
        return new CodeDispatchVO(job.id(), get(id));
    }

    @Audit("code.ide")
    public CodeDispatchVO openIde(Long id) {
        CodeRepo r = require(id);
        String args = json(java.util.Map.of("repoId", r.getId(), "path", r.getLocalPath()));
        DeviceJobVO job = deviceService.exec(currentUser.orgId(), r.getDeviceId(),
                new ExecCmd("ide.open", args));
        return new CodeDispatchVO(job.id(), get(id));
    }

    // MARK: - 本地执行结果回写

    @EventListener
    @Transactional
    public void onDeviceJobCompleted(DeviceJobCompleted event) {
        if (event.tool() == null) {
            return;
        }
        if (!event.tool().equals("code.git") && !event.tool().equals("code.build")
                && !event.tool().equals("ide.open")) {
            return;
        }
        Long repoId = null;
        try {
            JsonNode args = objectMapper.readTree(nvl(event.arguments()).isBlank() ? "{}" : event.arguments());
            if (args.hasNonNull("repoId")) {
                repoId = args.get("repoId").asLong();
            }
        } catch (Exception ex) {
            log.warn("code job arguments invalid: jobId={} error={}", event.jobId(), ex.getMessage());
            return;
        }
        if (repoId == null) {
            return;
        }
        CodeRepo repo = repoMapper.selectById(repoId);
        if (repo == null) {
            return;
        }
        JsonNode out = null;
        try {
            String raw = nvl(event.output());
            if (!raw.isBlank()) {
                out = objectMapper.readTree(raw);
            }
        } catch (Exception ex) {
            log.warn("code job output not json: jobId={} tool={} error={}", event.jobId(), event.tool(), ex.getMessage());
        }
        switch (event.tool()) {
            case "code.git" -> applyGitResult(repo, event.ok(), out, event.output());
            case "code.build" -> applyBuildResult(repo, event.ok(), out, event.output());
            case "ide.open" -> applyIdeResult(repo, event.ok(), out, event.output());
            default -> {
                return;
            }
        }
        repoMapper.updateById(repo);
    }

    private void applyGitResult(CodeRepo repo, boolean ok, JsonNode out, String raw) {
        repo.setLastSyncAt(OffsetDateTime.now());
        if (out == null) {
            repo.setStatus("error");
            repo.setLastSyncMessage(truncate("本机执行器返回无法解析的结果：" + nvl(raw), MAX_MESSAGE));
            return;
        }
        String status = out.path("status").asText(ok ? "ok" : "error");
        repo.setStatus(switch (status) {
            case "ok", "missing", "error" -> status;
            default -> ok ? "ok" : "error";
        });
        if (out.hasNonNull("branch")) {
            repo.setBranch(out.get("branch").asText(""));
        }
        if (out.hasNonNull("headSha")) {
            repo.setHeadSha(out.get("headSha").asText(""));
        }
        if (out.hasNonNull("headSubject")) {
            repo.setHeadSubject(truncate(out.get("headSubject").asText(""), 500));
        }
        repo.setDirtyCount(out.path("dirtyCount").asInt(0));
        repo.setAhead(out.path("ahead").asInt(0));
        repo.setBehind(out.path("behind").asInt(0));
        repo.setLastSyncMessage(truncate(out.path("message").asText(ok ? "同步完成" : "同步失败"), MAX_MESSAGE));
    }

    private void applyBuildResult(CodeRepo repo, boolean ok, JsonNode out, String raw) {
        repo.setLastBuildAt(OffsetDateTime.now());
        if (out == null) {
            repo.setLastBuildOk(ok);
            repo.setLastBuildMessage(ok ? "编译完成" : "编译失败");
            repo.setLastBuildOutput(truncate(nvl(raw), MAX_BUILD_OUTPUT));
            return;
        }
        int exitCode = out.path("exitCode").asInt(ok ? 0 : 1);
        repo.setLastBuildOk(ok && exitCode == 0);
        repo.setLastBuildMessage(truncate(out.path("message").asText(ok ? "编译成功" : "编译失败"), MAX_MESSAGE));
        repo.setLastBuildOutput(truncate(out.path("output").asText(""), MAX_BUILD_OUTPUT));
    }

    private void applyIdeResult(CodeRepo repo, boolean ok, JsonNode out, String raw) {
        if (!ok || out == null) {
            return;
        }
        String url = out.path("url").asText("");
        if (!url.isBlank()) {
            repo.setIdeUrl(url);
            repo.setIdeUpdatedAt(OffsetDateTime.now());
        }
    }

    // MARK: - helpers

    private CodeRepo require(Long id) {
        CodeRepo r = repoMapper.selectById(id);
        if (r == null || !r.getOrgId().equals(currentUser.orgId())) {
            throw BizException.notFound("代码仓库");
        }
        return r;
    }

    private List<CodeRepoDir> dirsOf(Long repoId) {
        return dirMapper.selectList(Wrappers.<CodeRepoDir>lambdaQuery()
                .eq(CodeRepoDir::getRepoId, repoId)
                .orderByDesc(CodeRepoDir::getActive)
                .orderByDesc(CodeRepoDir::getId));
    }

    private void retireActiveDirs(Long repoId) {
        CodeRepoDir patch = new CodeRepoDir();
        patch.setActive(false);
        patch.setRetiredAt(OffsetDateTime.now());
        dirMapper.update(patch, Wrappers.<CodeRepoDir>lambdaUpdate()
                .eq(CodeRepoDir::getRepoId, repoId)
                .eq(CodeRepoDir::getActive, true));
    }

    private void insertDir(CodeRepo repo, String deviceId, String path) {
        CodeRepoDir d = new CodeRepoDir();
        d.setOrgId(repo.getOrgId());
        d.setRepoId(repo.getId());
        d.setDeviceId(deviceId);
        d.setPath(path);
        d.setActive(true);
        d.setAddedAt(OffsetDateTime.now());
        dirMapper.insert(d);
    }

    private void resetSnapshot(CodeRepo r, String message) {
        r.setStatus("unknown");
        r.setBranch("");
        r.setHeadSha("");
        r.setHeadSubject("");
        r.setDirtyCount(0);
        r.setAhead(0);
        r.setBehind(0);
        r.setLastSyncAt(null);
        r.setLastSyncMessage(message);
    }

    private static String requireName(String name) {
        if (name == null || name.isBlank()) {
            throw new BizException(ErrorCode.BAD_REQUEST, "仓库名称不能为空");
        }
        return name.trim();
    }

    private static String requireDeviceId(String deviceId) {
        if (deviceId == null || deviceId.isBlank()) {
            throw new BizException(ErrorCode.BAD_REQUEST, "deviceId 不能为空");
        }
        return deviceId.trim();
    }

    private static String requireAbsolutePath(String path) {
        if (path == null || path.isBlank()) {
            throw new BizException(ErrorCode.BAD_REQUEST, "本地目录不能为空");
        }
        String p = path.trim();
        if (!p.startsWith("/")) {
            throw new BizException(ErrorCode.BAD_REQUEST, "本地目录必须是绝对路径");
        }
        while (p.length() > 1 && p.endsWith("/")) {
            p = p.substring(0, p.length() - 1);
        }
        return p;
    }

    private static String nvl(String s) {
        return s == null ? "" : s;
    }

    private static String truncate(String s, int max) {
        if (s == null) {
            return "";
        }
        return s.length() <= max ? s : s.substring(0, max);
    }

    private String json(Object value) {
        try {
            return objectMapper.writeValueAsString(value);
        } catch (Exception ex) {
            throw new BizException(ErrorCode.INTERNAL, "序列化任务参数失败");
        }
    }
}
