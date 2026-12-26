package cloud.xcy.workbench.mail.vo;

import cloud.xcy.workbench.mail.domain.Mail;

import java.time.OffsetDateTime;

public record MailVO(Long id, Long accountId, String subject, String fromName, String fromAddr,
                     String toAddrs, OffsetDateTime mailDate, String body, String htmlBody,
                     String folder, Integer isRead, Integer isStarred, String label) {

    public static MailVO from(Mail m) {
        return new MailVO(m.getId(), m.getAccountId(), m.getSubject(), m.getFromName(), m.getFromAddr(),
                m.getToAddrs(), m.getMailDate(), m.getBody(), m.getHtmlBody(), m.getFolder(),
                m.getIsRead(), m.getIsStarred(), m.getLabel());
    }
}
