package cloud.xcy.workbench.device.service;

/**
 * 设备任务回传完成事件。业务域（如代码工作区）监听它，把本地执行结果落到各自的表。
 */
public record DeviceJobCompleted(Long jobId, String deviceId, String tool, String arguments,
                                 boolean ok, String output) {
}
