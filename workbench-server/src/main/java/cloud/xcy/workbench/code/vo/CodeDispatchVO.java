package cloud.xcy.workbench.code.vo;

/**
 * 下发同步/构建/打开 IDE 后的回执：任务 id 用于轮询 /api/v1/devices/jobs/{id}。
 */
public record CodeDispatchVO(Long jobId, CodeRepoVO repo) {
}
