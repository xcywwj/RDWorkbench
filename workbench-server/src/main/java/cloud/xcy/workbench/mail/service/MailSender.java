package cloud.xcy.workbench.mail.service;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;
import cloud.xcy.workbench.mail.crypto.CryptoService;
import cloud.xcy.workbench.mail.domain.Mail;
import cloud.xcy.workbench.mail.domain.MailAccount;
import cloud.xcy.workbench.mail.dto.SendMailCmd;
import cloud.xcy.workbench.mail.mapper.MailMapper;
import jakarta.mail.Authenticator;
import jakarta.mail.Message;
import jakarta.mail.MessagingException;
import jakarta.mail.PasswordAuthentication;
import jakarta.mail.Session;
import jakarta.mail.Transport;
import jakarta.mail.internet.InternetAddress;
import jakarta.mail.internet.MimeMessage;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.OffsetDateTime;
import java.util.Properties;

/**
 * 服务端 SMTP 发信：凭据从 mail_account 解密，发完写入「已发送」。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class MailSender {

    private final MailAccountService accountService;
    private final CryptoService crypto;
    private final MailMapper mailMapper;

    public void send(Long orgId, SendMailCmd cmd) {
        if (cmd.accountId() == null) {
            throw new BizException(ErrorCode.BAD_REQUEST, "accountId 不能为空");
        }
        MailAccount account = accountService.requireInOrg(cmd.accountId(), orgId);
        String password = crypto.decrypt(account.getSmtpPassEnc());
        if (password.isEmpty()) {
            password = crypto.decrypt(account.getImapPassEnc());
        }
        if (password.isEmpty()) {
            throw new BizException(ErrorCode.INVALID_STATE, "SMTP 授权码未配置");
        }
        String username = account.getSmtpUser();
        if (username == null || username.isBlank()) {
            username = account.getAddress();
        }

        Properties props = new Properties();
        props.put("mail.smtp.host", account.getSmtpHost());
        props.put("mail.smtp.port", String.valueOf(account.getSmtpPort()));
        props.put("mail.smtp.ssl.enable", "true");
        props.put("mail.smtp.auth", "true");
        props.put("mail.smtp.auth.mechanisms", "LOGIN");
        props.put("mail.smtp.connectiontimeout", "10000");
        props.put("mail.smtp.timeout", "30000");
        props.put("mail.smtp.writetimeout", "30000");

        final String user = username;
        final String pass = password;
        Session session = Session.getInstance(props, new Authenticator() {
            @Override
            protected PasswordAuthentication getPasswordAuthentication() {
                return new PasswordAuthentication(user, pass);
            }
        });

        MimeMessage message = new MimeMessage(session);
        try {
            message.setFrom(new InternetAddress(account.getAddress()));
            message.setRecipients(Message.RecipientType.TO, InternetAddress.parse(cmd.to(), true));
            if (cmd.cc() != null && !cmd.cc().isBlank()) {
                message.setRecipients(Message.RecipientType.CC, InternetAddress.parse(cmd.cc(), true));
            }
            message.setSubject(cmd.subject() == null ? "" : cmd.subject(), "UTF-8");
            if (cmd.htmlBody() != null && !cmd.htmlBody().isBlank()) {
                message.setContent(cmd.htmlBody(), "text/html; charset=UTF-8");
            } else {
                message.setText(cmd.body() == null ? "" : cmd.body(), "UTF-8");
            }
            message.setSentDate(new java.util.Date());
            Transport.send(message);
        } catch (MessagingException ex) {
            // 上游 SMTP 报错常带服务器地址/账号，不直接回显给客户端
            log.warn("smtp send failed: {}", ex.getMessage());
            throw new BizException(ErrorCode.INVALID_STATE, "发信失败，请检查邮箱配置");
        }

        // 存一份到「已发送」
        Mail mail = new Mail();
        mail.setOrgId(account.getOrgId());
        mail.setAccountId(account.getId());
        mail.setSubject(cmd.subject() == null ? "" : cmd.subject());
        mail.setFromName(account.getDisplayName());
        mail.setFromAddr(account.getAddress());
        mail.setToAddrs(cmd.to());
        mail.setMailDate(OffsetDateTime.now());
        mail.setBody(cmd.body() == null ? "" : cmd.body());
        mail.setHtmlBody(cmd.htmlBody() == null ? "" : cmd.htmlBody());
        mail.setFolder("已发送");
        mail.setIsRead(1);
        mail.setIsStarred(0);
        mail.setLabel("");
        mail.setUid("sent-" + System.nanoTime());
        mail.setCreatedAt(OffsetDateTime.now());
        mailMapper.insert(mail);
        log.info("mail sent from {} to {}", account.getAddress(), cmd.to());
    }
}
