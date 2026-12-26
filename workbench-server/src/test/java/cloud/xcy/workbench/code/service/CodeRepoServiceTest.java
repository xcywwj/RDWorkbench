package cloud.xcy.workbench.code.service;

import cloud.xcy.workbench.code.domain.CodeRepo;
import cloud.xcy.workbench.code.domain.CodeRepoDir;
import cloud.xcy.workbench.code.dto.CodeRepoDtos;
import cloud.xcy.workbench.code.mapper.CodeRepoDirMapper;
import cloud.xcy.workbench.code.mapper.CodeRepoMapper;
import cloud.xcy.workbench.code.vo.CodeDispatchVO;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.device.dto.ExecCmd;
import cloud.xcy.workbench.device.service.DeviceJobCompleted;
import cloud.xcy.workbench.device.service.DeviceService;
import cloud.xcy.workbench.device.vo.DeviceJobVO;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.time.OffsetDateTime;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class CodeRepoServiceTest {

    private CodeRepoMapper repoMapper;
    private CodeRepoDirMapper dirMapper;
    private DeviceService deviceService;
    private CurrentUser currentUser;
    private CodeRepoService service;

    @BeforeEach
    void setUp() {
        repoMapper = mock(CodeRepoMapper.class);
        dirMapper = mock(CodeRepoDirMapper.class);
        deviceService = mock(DeviceService.class);
        currentUser = mock(CurrentUser.class);
        when(currentUser.orgId()).thenReturn(1L);
        when(currentUser.id()).thenReturn(2L);
        service = new CodeRepoService(repoMapper, dirMapper, deviceService, currentUser, new ObjectMapper());
    }

    @Test
    void createRejectsRelativePath() {
        assertThatThrownBy(() -> service.create(new CodeRepoDtos.CreateCmd(
                "demo", null, "", "main", "mac-1", "relative/path", "")))
                .isInstanceOf(BizException.class);
        verify(repoMapper, never()).insert(any(CodeRepo.class));
    }

    @Test
    void createStoresConfigAndFirstDir() {
        CodeRepoDtos.CreateCmd cmd = new CodeRepoDtos.CreateCmd(
                "demo", 5L, "git@x:demo.git", "main", "mac-1", "/Users/x/demo/", "npm run build");
        service.create(cmd);

        ArgumentCaptor<CodeRepo> repo = ArgumentCaptor.forClass(CodeRepo.class);
        verify(repoMapper).insert(repo.capture());
        assertThat(repo.getValue().getOrgId()).isEqualTo(1L);
        assertThat(repo.getValue().getLocalPath()).isEqualTo("/Users/x/demo");
        assertThat(repo.getValue().getStatus()).isEqualTo("unknown");
        assertThat(repo.getValue().getVersion()).isZero();
        ArgumentCaptor<CodeRepoDir> dir = ArgumentCaptor.forClass(CodeRepoDir.class);
        verify(dirMapper).insert(dir.capture());
        assertThat(dir.getValue().getActive()).isTrue();
        assertThat(dir.getValue().getPath()).isEqualTo("/Users/x/demo");
    }

    @Test
    void gitResultFeedsSnapshot() {
        CodeRepo repo = repo(7L);
        when(repoMapper.selectById(7L)).thenReturn(repo);
        service.onDeviceJobCompleted(new DeviceJobCompleted(11L, "mac-1", "code.git", "{\"repoId\":7}", true,
                "{\"status\":\"ok\",\"branch\":\"main\",\"headSha\":\"abc123\",\"headSubject\":\"feat: x\","
                        + "\"dirtyCount\":2,\"ahead\":1,\"behind\":0,\"message\":\"已同步\"}"));

        ArgumentCaptor<CodeRepo> cap = ArgumentCaptor.forClass(CodeRepo.class);
        verify(repoMapper).updateById(cap.capture());
        CodeRepo saved = cap.getValue();
        assertThat(saved.getStatus()).isEqualTo("ok");
        assertThat(saved.getBranch()).isEqualTo("main");
        assertThat(saved.getHeadSha()).isEqualTo("abc123");
        assertThat(saved.getDirtyCount()).isEqualTo(2);
        assertThat(saved.getAhead()).isEqualTo(1);
        assertThat(saved.getLastSyncMessage()).isEqualTo("已同步");
        assertThat(saved.getLastSyncAt()).isNotNull();
    }

    @Test
    void missingDirectoryMarksRepoMissing() {
        when(repoMapper.selectById(7L)).thenReturn(repo(7L));
        service.onDeviceJobCompleted(new DeviceJobCompleted(12L, "mac-1", "code.git", "{\"repoId\":7}", false,
                "{\"status\":\"missing\",\"message\":\"本地目录不存在：/old\"}"));

        ArgumentCaptor<CodeRepo> cap = ArgumentCaptor.forClass(CodeRepo.class);
        verify(repoMapper).updateById(cap.capture());
        assertThat(cap.getValue().getStatus()).isEqualTo("missing");
        assertThat(cap.getValue().getLastSyncMessage()).contains("本地目录不存在");
    }

    @Test
    void buildResultStoresOutput() {
        when(repoMapper.selectById(7L)).thenReturn(repo(7L));
        service.onDeviceJobCompleted(new DeviceJobCompleted(13L, "mac-1", "code.build", "{\"repoId\":7}", true,
                "{\"status\":\"ok\",\"exitCode\":0,\"message\":\"编译成功\",\"output\":\"BUILD OK\"}"));

        ArgumentCaptor<CodeRepo> cap = ArgumentCaptor.forClass(CodeRepo.class);
        verify(repoMapper).updateById(cap.capture());
        assertThat(cap.getValue().getLastBuildOk()).isTrue();
        assertThat(cap.getValue().getLastBuildMessage()).isEqualTo("编译成功");
        assertThat(cap.getValue().getLastBuildOutput()).isEqualTo("BUILD OK");
    }

    @Test
    void ideResultStoresUrl() {
        when(repoMapper.selectById(7L)).thenReturn(repo(7L));
        service.onDeviceJobCompleted(new DeviceJobCompleted(14L, "mac-1", "ide.open", "{\"repoId\":7}", true,
                "{\"status\":\"ok\",\"url\":\"http://127.0.0.1:55432/?token=t\"}"));

        ArgumentCaptor<CodeRepo> cap = ArgumentCaptor.forClass(CodeRepo.class);
        verify(repoMapper).updateById(cap.capture());
        assertThat(cap.getValue().getIdeUrl()).isEqualTo("http://127.0.0.1:55432/?token=t");
    }

    @Test
    void ignoredForResultOfAnotherRepoOwnerOrUnknownTool() {
        when(repoMapper.selectById(7L)).thenReturn(repo(7L));
        service.onDeviceJobCompleted(new DeviceJobCompleted(15L, "mac-1", "echo", "{\"repoId\":7}", true, "ok"));
        service.onDeviceJobCompleted(new DeviceJobCompleted(16L, "mac-1", "code.git", "not-json", true, "{}"));
        verify(repoMapper, never()).updateById(any(CodeRepo.class));
    }

    @Test
    void addDirRetiresOldDirAndResetsSnapshot() {
        CodeRepo repo = repo(7L);
        when(repoMapper.selectById(7L)).thenReturn(repo);
        when(dirMapper.selectList(any())).thenReturn(List.of());
        service.addDir(7L, new CodeRepoDtos.DirCmd("mac-2", "/Users/x/new-dir"));

        verify(dirMapper).update(any(CodeRepoDir.class), any());
        ArgumentCaptor<CodeRepoDir> inserted = ArgumentCaptor.forClass(CodeRepoDir.class);
        verify(dirMapper).insert(inserted.capture());
        assertThat(inserted.getValue().getDeviceId()).isEqualTo("mac-2");
        assertThat(inserted.getValue().getPath()).isEqualTo("/Users/x/new-dir");
        ArgumentCaptor<CodeRepo> cap = ArgumentCaptor.forClass(CodeRepo.class);
        verify(repoMapper).updateById(cap.capture());
        assertThat(cap.getValue().getLocalPath()).isEqualTo("/Users/x/new-dir");
        assertThat(cap.getValue().getDeviceId()).isEqualTo("mac-2");
        assertThat(cap.getValue().getStatus()).isEqualTo("unknown");
    }

    @Test
    void syncDispatchesStructuredGitArgs() {
        when(repoMapper.selectById(7L)).thenReturn(repo(7L));
        when(deviceService.exec(eq(1L), eq("mac-1"), any(ExecCmd.class)))
                .thenReturn(new DeviceJobVO(99L, "mac-1", "code.git", "{}", "pending", "",
                        OffsetDateTime.now(), null));

        CodeDispatchVO out = service.sync(7L);

        assertThat(out.jobId()).isEqualTo(99L);
        ArgumentCaptor<ExecCmd> cap = ArgumentCaptor.forClass(ExecCmd.class);
        verify(deviceService).exec(eq(1L), eq("mac-1"), cap.capture());
        assertThat(cap.getValue().tool()).isEqualTo("code.git");
        assertThat(cap.getValue().arguments()).contains("\"repoId\":7").contains("\"op\":\"sync\"");
    }

    @Test
    void buildRequiresCommand() {
        when(repoMapper.selectById(7L)).thenReturn(repo(7L));
        assertThatThrownBy(() -> service.build(7L)).isInstanceOf(BizException.class);
    }

    @Test
    void foreignOrgRepoIsNotFound() {
        CodeRepo repo = repo(7L);
        repo.setOrgId(99L);
        when(repoMapper.selectById(7L)).thenReturn(repo);
        assertThatThrownBy(() -> service.get(7L)).isInstanceOf(BizException.class);
    }

    private static CodeRepo repo(Long id) {
        CodeRepo r = new CodeRepo();
        r.setId(id);
        r.setOrgId(1L);
        r.setName("demo");
        r.setDeviceId("mac-1");
        r.setLocalPath("/Users/x/demo");
        r.setBuildCmd("");
        r.setStatus("unknown");
        r.setVersion(1L);
        return r;
    }
}
