package cloud.xcy.workbench.device.service;

import cloud.xcy.workbench.auth.domain.SysUser;
import cloud.xcy.workbench.auth.mapper.SysUserMapper;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.device.domain.Device;
import cloud.xcy.workbench.device.dto.ExecCmd;
import cloud.xcy.workbench.device.mapper.DeviceJobMapper;
import cloud.xcy.workbench.device.mapper.DeviceMapper;
import cloud.xcy.workbench.device.ws.DeviceRegistry;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class DeviceServiceTest {

    private DeviceMapper deviceMapper;
    private SysUserMapper userMapper;
    private DeviceService service;

    @BeforeEach
    void setUp() {
        deviceMapper = mock(DeviceMapper.class);
        userMapper = mock(SysUserMapper.class);
        service = new DeviceService(deviceMapper, mock(DeviceJobMapper.class),
                mock(DeviceRegistry.class), userMapper, event -> { });
        SysUser user = new SysUser();
        user.setId(1L);
        user.setOrgId(9L);
        when(userMapper.selectById(1L)).thenReturn(user);
    }

    @Test
    void registerRejectsDeviceOwnedByAnotherAccount() {
        Device existing = device(5L, 2L, 5L, "mac-1");
        when(deviceMapper.selectOne(any())).thenReturn(existing);

        assertThatThrownBy(() -> service.register(1L, "mac-1", "n", "mac", "[]"))
                .isInstanceOf(BizException.class);
        verify(deviceMapper, never()).updateById(any(Device.class));
    }

    @Test
    void registerDoesNotRewriteOrgOfExistingDevice() {
        Device existing = device(5L, 1L, 5L, "mac-1");
        when(deviceMapper.selectOne(any())).thenReturn(existing);

        service.register(1L, "mac-1", "n", "mac", "[]");

        ArgumentCaptor<Device> captor = ArgumentCaptor.forClass(Device.class);
        verify(deviceMapper).updateById(captor.capture());
        // 请求者属于 org 9，但设备原来属于 org 5，归属不能跟着账号变
        assertThat(captor.getValue().getOrgId()).isEqualTo(5L);
        assertThat(captor.getValue().getOwnerUserId()).isEqualTo(1L);
    }

    @Test
    void newDeviceBindsOwnerAndOrg() {
        when(deviceMapper.selectOne(any())).thenReturn(null);

        service.register(1L, "mac-new", "n", "mac", "[]");

        ArgumentCaptor<Device> captor = ArgumentCaptor.forClass(Device.class);
        verify(deviceMapper).insert(captor.capture());
        assertThat(captor.getValue().getOwnerUserId()).isEqualTo(1L);
        assertThat(captor.getValue().getOrgId()).isEqualTo(9L);
    }

    @Test
    void execRejectsToolsOutsideWhitelist() {
        assertThatThrownBy(() -> service.exec(9L, "mac-1", new ExecCmd("run_shell", "{}")))
                .isInstanceOf(BizException.class);
        verify(deviceMapper, never()).selectOne(any());
    }

    private static Device device(Long id, Long ownerUserId, Long orgId, String deviceId) {
        Device d = new Device();
        d.setId(id);
        d.setOwnerUserId(ownerUserId);
        d.setOrgId(orgId);
        d.setDeviceId(deviceId);
        d.setStatus(1);
        return d;
    }
}
