package cloud.xcy.workbench.mail.dto;

public final class MailDtos {

    private MailDtos() {
    }

    public record AccountCmd(String provider, String address, String displayName, Integer enabled,
                             String imapHost, Integer imapPort, Integer imapTls, String imapUser,
                             String imapPass, String smtpHost, Integer smtpPort, Integer smtpTls,
                             String smtpUser, String smtpPass, Integer syncLimit) {
    }
}
