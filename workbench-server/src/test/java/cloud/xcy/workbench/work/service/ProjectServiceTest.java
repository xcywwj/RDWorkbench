package cloud.xcy.workbench.work.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.work.domain.Project;
import cloud.xcy.workbench.work.dto.ProjectCreateCmd;
import cloud.xcy.workbench.work.dto.ProjectUpdateCmd;
import cloud.xcy.workbench.work.mapper.ProjectMapper;
import cloud.xcy.workbench.work.vo.ProjectVO;
import cloud.xcy.workbench.sync.service.ChangeLogService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class ProjectServiceTest {

    @Mock
    private ProjectMapper projectMapper;

    @Mock
    private CurrentUser currentUser;

    @Mock
    private ChangeLogService changeLogService;

    @InjectMocks
    private ProjectService projectService;

    @Test
    void createBindsCurrentOrgAndInitialVersion() {
        when(currentUser.orgId()).thenReturn(7L);

        ProjectVO vo = projectService.create(new ProjectCreateCmd(
                "分离式改造", null, null, null, null, null, null, null));

        ArgumentCaptor<Project> captor = ArgumentCaptor.forClass(Project.class);
        verify(projectMapper).insert(captor.capture());
        Project saved = captor.getValue();
        assertEquals(7L, saved.getOrgId());
        assertEquals(0L, saved.getVersion());
        assertFalse(saved.getDeleted());
        assertEquals("进行中", saved.getStatus());
        assertEquals(0, saved.getProgress());
        assertEquals("分离式改造", vo.name());
    }

    @Test
    void updateWithStaleVersionThrowsConflict() {
        Project existing = new Project();
        existing.setId(1L);
        existing.setOrgId(7L);
        existing.setVersion(1L);
        when(projectMapper.selectById(1L)).thenReturn(existing);
        when(currentUser.orgId()).thenReturn(7L);
        when(projectMapper.updateById(any(Project.class))).thenReturn(0);

        ProjectUpdateCmd cmd = new ProjectUpdateCmd(null, null, null, null, 50, null, null, null, null, 0L);
        BizException ex = assertThrows(BizException.class, () -> projectService.update(1L, cmd));

        assertEquals(ErrorCode.CONFLICT.getCode(), ex.getCode());
    }

    @Test
    void getCrossOrgIsForbidden() {
        Project other = new Project();
        other.setId(9L);
        other.setOrgId(99L);
        when(projectMapper.selectById(9L)).thenReturn(other);
        when(currentUser.orgId()).thenReturn(7L);

        BizException ex = assertThrows(BizException.class, () -> projectService.get(9L));

        assertEquals(ErrorCode.FORBIDDEN.getCode(), ex.getCode());
    }
}
