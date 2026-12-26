package cloud.xcy.workbench.device.service;

import cloud.xcy.workbench.auth.domain.SysUser;
import cloud.xcy.workbench.auth.mapper.SysUserMapper;
import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.device.domain.Device;
import cloud.xcy.workbench.device.domain.DeviceJob;
import cloud.xcy.workbench.device.dto.ExecCmd;
import cloud.xcy.workbench.device.mapper.DeviceJobMapper;
import cloud.xcy.workbench.device.mapper.DeviceMapper;
import cloud.xcy.workbench.device.vo.DeviceJobVO;
import cloud.xcy.workbench.device.vo.DeviceVO;
import cloud.xcy.workbench.device.ws.DeviceRegistry;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.context.ApplicationEventPublisher;
import org.springframework.stereotype.Service;

import java.time.OffsetDateTime;
import java.util.List;
import java.util.Map;
import java.util.Set;

@Slf4j
@Service
@RequiredArgsConstructor
public class DeviceService {

    /**
     * 服务端工具白名单。
     *
     * <p>echo/uptime 是连通性探针；code.git / code.build / ide.open 属于代码工作区，
     * 只能由本机 macOS 执行器在「本机目录 + 命令确认」后执行，服务端不做路径/命令的信任背书。
     * 仍禁止任意 shell/ssh 工具。</p>
     */
    public static final Set<String> ALLOWED_TOOLS = Set.of(
            "echo", "uptime", "code.git", "code.build", "ide.open");

    /** 代码类任务的输出上限放宽：构建日志/同步快照是结构化 JSON，不能截成非法 JSON。 */
    private static final int RESULT_LIMIT = 4000;
    private static final int CODE_RESULT_LIMIT = 20000;

    private static final int MAX_DEVICE_ID_LEN = 64;

    private final DeviceMapper deviceMapper;
    private final DeviceJobMapper jobMapper;
    private final DeviceRegistry registry;
    private final SysUserMapper userMapper;
    private final ApplicationEventPublisher events;

    /**
     * 设备注册。deviceId 全局唯一，归属绑定到首次注册的账号：
     * 其他账号（含同组织成员）不能改挂，也不能改写已有设备的 orgId。
     *
     * @return 注册后的设备
     * @throws BizException 设备已被其他账号占用 / 参数非法
     */
    public Device register(Long userId, String deviceId, String name, String clientType, String capabilities) {
        if (deviceId == null || deviceId.isBlank() || deviceId.length() > MAX_DEVICE_ID_LEN) {
            throw new BizException(ErrorCode.BAD_REQUEST, "deviceId 非法");
        }
        SysUser user = userMapper.selectById(userId);
        Long orgId = user == null || user.getOrgId() == null ? 1L : user.getOrgId();

        Device device = deviceMapper.selectOne(Wrappers.<Device>lambdaQuery()
                .eq(Device::getDeviceId, deviceId));
        if (device == null) {
            device = new Device();
            device.setOrgId(orgId);
            device.setOwnerUserId(userId);
            device.setDeviceId(deviceId);
            device.setName(name);
            device.setClientType(clientType);
            device.setCapabilities(capabilities);
            device.setStatus(1);
            device.setLastSeen(OffsetDateTime.now());
            device.setCreatedAt(OffsetDateTime.now());
            deviceMapper.insert(device);
            return device;
        }
        // 老数据没有 owner：只允许同组织账号认领一次，认领后不可再转手
        if (device.getOwnerUserId() == null) {
            if (!device.getOrgId().equals(orgId)) {
                throw new BizException(ErrorCode.FORBIDDEN, "设备已被占用");
            }
            device.setOwnerUserId(userId);
        } else if (!device.getOwnerUserId().equals(userId)) {
            log.warn("device register rejected: deviceId={} owner={} requester={}", deviceId,
                    device.getOwnerUserId(), userId);
            throw new BizException(ErrorCode.FORBIDDEN, "设备已被占用");
        }
        // 归属账号与组织一经写入不再变更
        device.setName(name);
        device.setClientType(clientType);
        device.setCapabilities(capabilities);
        device.setStatus(1);
        device.setLastSeen(OffsetDateTime.now());
        deviceMapper.updateById(device);
        return device;
    }

    public void touch(String deviceId) {
        deviceMapper.update(null, Wrappers.<Device>lambdaUpdate()
                .eq(Device::getDeviceId, deviceId)
                .set(Device::getLastSeen, OffsetDateTime.now())
                .set(Device::getStatus, 1));
    }

    public void markOffline(String deviceId) {
        // 只有当前没有任何活跃连接时才标离线，避免旧会话关闭时把新连接标掉
        if (registry.online(deviceId)) {
            return;
        }
        deviceMapper.update(null, Wrappers.<Device>lambdaUpdate()
                .eq(Device::getDeviceId, deviceId)
                .set(Device::getStatus, 0));
    }

    public List<DeviceVO> list(Long orgId) {
        return deviceMapper.selectList(Wrappers.<Device>lambdaQuery()
                        .eq(Device::getOrgId, orgId)
                        .orderByDesc(Device::getLastSeen))
                .stream().map(DeviceVO::from).toList();
    }

    public DeviceJobVO exec(Long orgId, String deviceId, ExecCmd cmd) {
        if (!ALLOWED_TOOLS.contains(cmd.tool())) {
            throw new BizException(ErrorCode.BAD_REQUEST, "不支持的工具");
        }
        Device device = deviceMapper.selectOne(Wrappers.<Device>lambdaQuery()
                .eq(Device::getDeviceId, deviceId)
                .eq(Device::getOrgId, orgId));
        if (device == null) {
            throw BizException.notFound("设备");
        }
        if (!registry.online(deviceId)) {
            throw new BizException(ErrorCode.INVALID_STATE, "设备不在线");
        }
        DeviceJob job = new DeviceJob();
        job.setOrgId(orgId);
        job.setDeviceId(deviceId);
        job.setTool(cmd.tool());
        job.setArguments(cmd.arguments() == null ? "{}" : cmd.arguments());
        job.setStatus("pending");
        job.setResult("");
        job.setCreatedAt(OffsetDateTime.now());
        jobMapper.insert(job);

        boolean sent = registry.send(deviceId, Map.of(
                "type", "tool.invoke",
                "jobId", job.getId(),
                "tool", job.getTool(),
                "arguments", job.getArguments()));
        if (!sent) {
            job.setStatus("failed");
            job.setResult("设备连接已断开");
            job.setFinishedAt(OffsetDateTime.now());
            jobMapper.updateById(job);
        }
        return DeviceJobVO.from(job);
    }

    /**
     * 回传执行结果。必须带上来话连接已注册的 deviceId：
     * 只允许更新「同一设备、状态仍为 pending」的任务，防止跨设备/跨组织伪造结果。
     */
    public void completeJob(Long jobId, String deviceId, boolean ok, String output) {
        if (jobId == null || jobId <= 0 || deviceId == null || deviceId.isBlank()) {
            return;
        }
        DeviceJob job = jobMapper.selectById(jobId);
        if (job == null || !job.getDeviceId().equals(deviceId) || !"pending".equals(job.getStatus())) {
            log.debug("device job result ignored: jobId={} deviceId={} (not owned or not pending)", jobId, deviceId);
            return;
        }
        int limit = job.getTool() != null && (job.getTool().startsWith("code.") || "ide.open".equals(job.getTool()))
                ? CODE_RESULT_LIMIT : RESULT_LIMIT;
        String result = output == null ? "" : output.substring(0, Math.min(limit, output.length()));
        int rows = jobMapper.update(null, Wrappers.<DeviceJob>lambdaUpdate()
                .eq(DeviceJob::getId, jobId)
                .eq(DeviceJob::getDeviceId, deviceId)
                .eq(DeviceJob::getStatus, "pending")
                .set(DeviceJob::getStatus, ok ? "succeeded" : "failed")
                .set(DeviceJob::getResult, result)
                .set(DeviceJob::getFinishedAt, OffsetDateTime.now()));
        if (rows == 0) {
            log.debug("device job result ignored: jobId={} deviceId={} (not owned or not pending)", jobId, deviceId);
            return;
        }
        try {
            events.publishEvent(new DeviceJobCompleted(jobId, deviceId, job.getTool(), job.getArguments(), ok, result));
        } catch (Exception ex) {
            // 结果已写回设备任务，业务域回写失败不能影响其他逻辑
            log.warn("device job event handling failed: jobId={} tool={} error={}", jobId, job.getTool(), ex.getMessage());
        }
    }

    public DeviceJobVO job(Long orgId, Long id) {
        DeviceJob job = jobMapper.selectById(id);
        if (job == null || !job.getOrgId().equals(orgId)) {
            throw BizException.notFound("任务");
        }
        return DeviceJobVO.from(job);
    }
}
