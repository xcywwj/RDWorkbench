package cloud.xcy.workbench.setting.controller;

import cloud.xcy.workbench.common.api.Result;
import cloud.xcy.workbench.setting.service.SettingService;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

@RestController
@RequestMapping("/api/v1/settings")
@RequiredArgsConstructor
public class SettingController {

    private final SettingService settingService;

    public record PutCmd(String scope, String key, String value) {
    }

    public record BulkCmd(String scope, Map<String, String> items) {
    }

    @GetMapping
    public Result<Map<String, String>> all(@RequestParam(defaultValue = "client") String scope) {
        return Result.ok(settingService.all(scope));
    }

    @PutMapping
    public Result<Void> put(@RequestBody PutCmd cmd) {
        settingService.put(cmd.scope() == null ? "client" : cmd.scope(), cmd.key(), cmd.value());
        return Result.ok();
    }

    @PostMapping("/bulk")
    public Result<Integer> bulk(@RequestBody BulkCmd cmd) {
        return Result.ok(settingService.bulk(cmd.scope() == null ? "client" : cmd.scope(),
                cmd.items() == null ? Map.of() : cmd.items()));
    }
}
