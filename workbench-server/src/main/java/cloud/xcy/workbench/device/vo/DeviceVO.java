package cloud.xcy.workbench.device.vo;

import cloud.xcy.workbench.device.domain.Device;

import java.time.OffsetDateTime;

public record DeviceVO(Long id, String deviceId, String name, String clientType, String capabilities,
                       Integer status, OffsetDateTime lastSeen) {

    public static DeviceVO from(Device device) {
        return new DeviceVO(device.getId(), device.getDeviceId(), device.getName(),
                device.getClientType(), device.getCapabilities(), device.getStatus(), device.getLastSeen());
    }
}
