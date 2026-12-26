package cloud.xcy.workbench.auth.vo;

import cloud.xcy.workbench.auth.domain.SysDevice;

import java.time.OffsetDateTime;

public record SessionVO(String clientType, String deviceName, OffsetDateTime lastSeen, Integer status,
                        boolean current) {

    public static SessionVO of(SysDevice device, String currentClientType) {
        return new SessionVO(device.getClientType(), device.getDeviceName(), device.getLastSeen(),
                device.getStatus(), device.getClientType().equals(currentClientType));
    }
}
