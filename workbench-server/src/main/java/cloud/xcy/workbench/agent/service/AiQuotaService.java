package cloud.xcy.workbench.agent.service;

import cloud.xcy.workbench.agent.mapper.AiRunMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.time.ZoneId;

/**
 * AI token 配额（按组织、按自然日）。
 * 0 表示不限制，保留给自用部署；对外开放时应配置成真实额度，
 * 后续接充值/分配时把这里的「固定额度」换成账户余额即可。
 */
@Service
@RequiredArgsConstructor
public class AiQuotaService {

    private final AiRunMapper runMapper;

    @Value("${wb.ai.daily-token-limit:0}")
    private long dailyTokenLimit;

    public boolean enabled() {
        return dailyTokenLimit > 0;
    }

    public long usedToday(Long orgId) {
        OffsetDateTime startOfDay = LocalDate.now(ZoneId.systemDefault())
                .atStartOfDay(ZoneId.systemDefault()).toOffsetDateTime();
        return runMapper.sumTokensSince(orgId, startOfDay);
    }

    public long remainingToday(Long orgId) {
        if (!enabled()) {
            return Long.MAX_VALUE;
        }
        return Math.max(0, dailyTokenLimit - usedToday(orgId));
    }

    public void assertAvailable(Long orgId) {
        if (!enabled()) {
            return;
        }
        if (usedToday(orgId) >= dailyTokenLimit) {
            throw new cloud.xcy.workbench.common.exception.BizException(
                    cloud.xcy.workbench.common.api.ErrorCode.INVALID_STATE,
                    "今日 AI 额度已用完，请联系管理员增加额度");
        }
    }
}
