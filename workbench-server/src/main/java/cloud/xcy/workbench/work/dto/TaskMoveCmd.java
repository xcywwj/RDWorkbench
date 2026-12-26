package cloud.xcy.workbench.work.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

/**
 * 看板拖动：把任务移到 status 列，并插到 beforeId 之前；beforeId 为空表示放到列尾。
 * 由服务端按整列重新分配 sort，避免客户端只重排已加载子集造成 sort 撞车。
 */
public record TaskMoveCmd(
        @NotBlank @Size(max = 32) String status,
        Long beforeId) {
}
