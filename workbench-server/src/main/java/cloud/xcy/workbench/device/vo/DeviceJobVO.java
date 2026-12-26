package cloud.xcy.workbench.device.vo;

import cloud.xcy.workbench.device.domain.DeviceJob;

import java.time.OffsetDateTime;

public record DeviceJobVO(Long id, String deviceId, String tool, String arguments, String status,
                          String result, OffsetDateTime createdAt, OffsetDateTime finishedAt) {

    public static DeviceJobVO from(DeviceJob job) {
        return new DeviceJobVO(job.getId(), job.getDeviceId(), job.getTool(), job.getArguments(),
                job.getStatus(), job.getResult(), job.getCreatedAt(), job.getFinishedAt());
    }
}
