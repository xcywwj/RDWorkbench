package cloud.xcy.workbench.agent.brief;

import cloud.xcy.workbench.work.domain.Report;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * 每 5 分钟扫一次待归档报告，把晨报 / 工作总结追加到两个固定会话。
 * 报告由客户端生成，这里只负责归档，不重复调用模型。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class BriefArchiveJob {

    private final BriefArchiveService service;

    @Scheduled(fixedDelay = 300_000L, initialDelay = 60_000L)
    public void tick() {
        int archived = 0;
        for (Report report : service.pendingReports()) {
            try {
                if (service.archive(report)) {
                    archived++;
                }
            } catch (BriefArchiveService.AlreadyArchived ignored) {
                // 已归档，跳过
            } catch (Exception ex) {
                log.warn("brief archive failed for report {}: {}", report.getId(), ex.getMessage());
            }
        }
        if (archived > 0) {
            log.info("brief archive appended {} reports", archived);
        }
    }
}
