package cloud.xcy.workbench.device.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.device.dto.ExecCmd;
import cloud.xcy.workbench.device.service.DeviceService;
import cloud.xcy.workbench.device.vo.DeviceJobVO;
import cloud.xcy.workbench.device.vo.DeviceVO;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/v1/devices")
@RequiredArgsConstructor
public class DeviceController {

    private final DeviceService deviceService;
    private final CurrentUser currentUser;

    @GetMapping
    public Result<List<DeviceVO>> list() {
        return Result.ok(deviceService.list(currentUser.orgId()));
    }

    @PostMapping("/{deviceId}/exec")
    public Result<DeviceJobVO> exec(@PathVariable String deviceId, @Valid @RequestBody ExecCmd cmd) {
        return Result.ok(deviceService.exec(currentUser.orgId(), deviceId, cmd));
    }

    @GetMapping("/jobs/{id}")
    public Result<DeviceJobVO> job(@PathVariable Long id) {
        return Result.ok(deviceService.job(currentUser.orgId(), id));
    }
}
