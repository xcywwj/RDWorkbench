package cloud.xcy.workbench.mail.vo;

import cloud.xcy.workbench.mail.domain.MailAccount;

import java.time.OffsetDateTime;

/** 凭据只回传「是否已配置」，不回传密码。 */
public record MailAccountVO(Long id, String provider, String address, String displayName, Integer enabled,
                            String imapHost, Integer imapPort, Integer imapTls, String imapUser,
                            boolean hasImapPass, String smtpHost, Integer smtpPort, Integer smtpTls,
                            String smtpUser, boolean hasSmtpPass, Integer syncLimit,
                            OffsetDateTime lastSync, String lastError) {

    public static MailAccountVO from(MailAccount a) {
        return new MailAccountVO(a.getId(), a.getProvider(), a.getAddress(), a.getDisplayName(),
                a.getEnabled(), a.getImapHost(), a.getImapPort(), a.getImapTls(), a.getImapUser(),
                a.getImapPassEnc() != null && !a.getImapPassEnc().isEmpty(),
                a.getSmtpHost(), a.getSmtpPort(), a.getSmtpTls(), a.getSmtpUser(),
                a.getSmtpPassEnc() != null && !a.getSmtpPassEnc().isEmpty(),
                a.getSyncLimit(), a.getLastSync(), a.getLastError());
    }
}
