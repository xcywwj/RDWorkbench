package cloud.xcy.workbench.mail.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.common.security.CurrentUser;
import cloud.xcy.workbench.common.support.UrlSafety;
import cloud.xcy.workbench.mail.crypto.CryptoService;
import cloud.xcy.workbench.mail.domain.MailAccount;
import cloud.xcy.workbench.mail.dto.MailDtos;
import cloud.xcy.workbench.mail.mapper.MailAccountMapper;
import cloud.xcy.workbench.mail.vo.MailAccountVO;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.time.OffsetDateTime;
import java.util.List;

@Service
@RequiredArgsConstructor
public class MailAccountService {

    private final MailAccountMapper accountMapper;
    private final CryptoService crypto;
    private final CurrentUser currentUser;

    public List<MailAccountVO> list() {
        return accountMapper.selectList(Wrappers.<MailAccount>lambdaQuery()
                        .eq(MailAccount::getOrgId, currentUser.orgId())
                        .orderByAsc(MailAccount::getId))
                .stream().map(MailAccountVO::from).toList();
    }

    @Transactional
    public MailAccountVO create(MailDtos.AccountCmd cmd) {
        MailAccount a = new MailAccount();
        a.setOrgId(currentUser.orgId());
        apply(a, cmd);
        a.setCreatedAt(OffsetDateTime.now());
        accountMapper.insert(a);
        return MailAccountVO.from(a);
    }

    @Transactional
    public MailAccountVO update(Long id, MailDtos.AccountCmd cmd) {
        MailAccount a = require(id);
        apply(a, cmd);
        accountMapper.updateById(a);
        return MailAccountVO.from(accountMapper.selectById(id));
    }

    public void delete(Long id) {
        require(id);
        accountMapper.deleteById(id);
    }

    /** 给收信器用：显式 orgId，不依赖登录上下文。 */
    public List<MailAccount> enabledAccounts() {
        return accountMapper.selectList(Wrappers.<MailAccount>lambdaQuery()
                .eq(MailAccount::getEnabled, 1));
    }

    public List<MailAccount> enabledAccounts(Long orgId) {
        return accountMapper.selectList(Wrappers.<MailAccount>lambdaQuery()
                .eq(MailAccount::getOrgId, orgId)
                .eq(MailAccount::getEnabled, 1));
    }

    /** 后台收信器用：显式按账户 id 取，不依赖登录上下文。 */
    public MailAccount requireById(Long id) {
        return accountMapper.selectById(id);
    }

    /**
     * 请求线程用：账户必须属于当前组织。
     * 所有「按 id 操作邮箱账户」的入口都必须走这里，否则可跨租户发信/收信。
     */
    public MailAccount requireInOrg(Long id, Long orgId) {
        MailAccount account = accountMapper.selectById(id);
        if (account == null || !account.getOrgId().equals(orgId)) {
            throw BizException.notFound("邮箱账户");
        }
        return account;
    }

    public void updateSyncState(Long id, OffsetDateTime lastSync, String lastError, String lastUid) {
        MailAccount a = accountMapper.selectById(id);
        if (a == null) return;
        a.setLastSync(lastSync);
        a.setLastError(lastError == null ? "" : lastError.substring(0, Math.min(500, lastError.length())));
        if (lastUid != null) a.setLastUid(lastUid);
        accountMapper.updateById(a);
    }

    private MailAccount require(Long id) {
        MailAccount a = accountMapper.selectById(id);
        if (a == null) throw BizException.notFound("邮箱账户");
        if (!a.getOrgId().equals(currentUser.orgId())) throw new BizException(ErrorCode.FORBIDDEN);
        return a;
    }

    private void apply(MailAccount a, MailDtos.AccountCmd cmd) {
        UrlSafety.assertMailHost(cmd.imapHost(), "imapHost");
        UrlSafety.assertMailHost(cmd.smtpHost(), "smtpHost");
        UrlSafety.assertPort(cmd.imapPort(), "imapPort");
        UrlSafety.assertPort(cmd.smtpPort(), "smtpPort");
        if (cmd.provider() != null) a.setProvider(cmd.provider());
        if (cmd.address() != null) a.setAddress(cmd.address());
        if (cmd.displayName() != null) a.setDisplayName(cmd.displayName());
        if (cmd.enabled() != null) a.setEnabled(cmd.enabled());
        if (cmd.imapHost() != null) a.setImapHost(cmd.imapHost());
        if (cmd.imapPort() != null) a.setImapPort(cmd.imapPort());
        if (cmd.imapTls() != null) a.setImapTls(cmd.imapTls());
        if (cmd.imapUser() != null) a.setImapUser(cmd.imapUser());
        if (StringUtils.hasText(cmd.imapPass())) a.setImapPassEnc(crypto.encrypt(cmd.imapPass()));
        if (cmd.smtpHost() != null) a.setSmtpHost(cmd.smtpHost());
        if (cmd.smtpPort() != null) a.setSmtpPort(cmd.smtpPort());
        if (cmd.smtpTls() != null) a.setSmtpTls(cmd.smtpTls());
        if (cmd.smtpUser() != null) a.setSmtpUser(cmd.smtpUser());
        if (StringUtils.hasText(cmd.smtpPass())) a.setSmtpPassEnc(crypto.encrypt(cmd.smtpPass()));
        if (cmd.syncLimit() != null) a.setSyncLimit(cmd.syncLimit());
    }
}
