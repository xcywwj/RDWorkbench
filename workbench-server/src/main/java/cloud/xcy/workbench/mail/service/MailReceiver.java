package cloud.xcy.workbench.mail.service;

import cloud.xcy.workbench.mail.crypto.CryptoService;
import cloud.xcy.workbench.mail.domain.Mail;
import cloud.xcy.workbench.mail.domain.MailAccount;
import cloud.xcy.workbench.mail.mapper.MailMapper;
import com.baomidou.mybatisplus.core.toolkit.Wrappers;
import jakarta.mail.Address;
import jakarta.mail.BodyPart;
import jakarta.mail.Folder;
import jakarta.mail.Message;
import jakarta.mail.Multipart;
import jakarta.mail.Session;
import jakarta.mail.Store;
import jakarta.mail.UIDFolder;
import jakarta.mail.internet.InternetAddress;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.util.Properties;

/**
 * 服务端 IMAP 收信：定时拉取启用账户的最近 N 封，按 uid 去重写入 mails。
 * 凭据从 mail_account 解密（AES-GCM），不落日志。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class MailReceiver {

    private final MailAccountService accountService;
    private final MailMapper mailMapper;
    private final CryptoService crypto;

    @Scheduled(fixedDelay = 300_000L)
    public void scheduledSync() {
        for (MailAccount account : accountService.enabledAccounts()) {
            try {
                sync(account, account.getOrgId());
            } catch (Exception ex) {
                log.warn("mail sync failed for {}: {}", account.getAddress(), ex.getMessage());
                accountService.updateSyncState(account.getId(), OffsetDateTime.now(), ex.getMessage(), null);
            }
        }
    }

    public int sync(MailAccount account, Long orgId) throws Exception {
        String password = crypto.decrypt(account.getImapPassEnc());
        if (password.isEmpty()) {
            throw new IllegalStateException("IMAP 密码未配置");
        }
        Properties props = new Properties();
        props.put("mail.store.protocol", "imaps");
        props.put("mail.imaps.host", account.getImapHost());
        props.put("mail.imaps.port", String.valueOf(account.getImapPort()));
        props.put("mail.imaps.ssl.enable", "true");
        props.put("mail.imaps.connectiontimeout", "10000");
        props.put("mail.imaps.timeout", "20000");
        // QQ/163 等只认 LOGIN 命令，不支持 AUTHENTICATE PLAIN
        props.put("mail.imaps.auth.mechanisms", "LOGIN");
        props.put("mail.imap.auth.mechanisms", "LOGIN");

        Session session = Session.getInstance(props);
        int imported = 0;
        try (Store store = session.getStore("imaps")) {
            String username = account.getImapUser();
            if (username == null || username.isBlank()) {
                username = account.getAddress();
            }
            store.connect(account.getImapHost(), account.getImapPort(), username, password);
            // 网易（163/126）要求客户端先声明 ID，否则 EXAMINE 报 Unsafe Login
            if (store instanceof org.eclipse.angus.mail.imap.IMAPStore imapStore) {
                try {
                    java.util.Map<String, String> id = new java.util.HashMap<>();
                    id.put("name", "RDWorkbench");
                    id.put("version", "1.0.0");
                    id.put("vendor", "xcy");
                    imapStore.id(id);
                } catch (Exception ignored) {
                    log.debug("imap id command failed: {}", ignored.getMessage());
                }
            }
            Folder inbox = store.getFolder("INBOX");
            inbox.open(Folder.READ_ONLY);
            int total = inbox.getMessageCount();
            int limit = Math.min(Math.max(account.getSyncLimit() == null ? 20 : account.getSyncLimit(), 1), 100);
            int start = Math.max(1, total - limit + 1);
            if (total > 0) {
                Message[] messages = inbox.getMessages(start, total);
                for (int i = messages.length - 1; i >= 0; i--) {
                    Message message = messages[i];
                    String uid = String.valueOf(((UIDFolder) inbox).getUID(message));
                    Long exists = mailMapper.selectCount(Wrappers.<Mail>lambdaQuery()
                            .eq(Mail::getAccountId, account.getId())
                            .eq(Mail::getUid, uid));
                    if (exists != null && exists > 0) continue;
                    try {
                        mailMapper.insert(toMail(account, orgId, uid, message));
                        imported++;
                    } catch (org.springframework.dao.DuplicateKeyException ignored) {
                        // 定时任务与手动同步并发时同一 uid 可能同时插入，唯一索引兜底
                    }
                }
            }
            inbox.close(false);
        }
        accountService.updateSyncState(account.getId(), OffsetDateTime.now(), "", account.getLastUid());
        return imported;
    }

    private Mail toMail(MailAccount account, Long orgId, String uid, Message message) {
        Mail mail = new Mail();
        mail.setOrgId(orgId);
        mail.setAccountId(account.getId());
        try {
            mail.setSubject(message.getSubject() == null ? "" : message.getSubject());
            Address[] from = message.getFrom();
            if (from != null && from.length > 0 && from[0] instanceof InternetAddress addr) {
                mail.setFromAddr(addr.getAddress());
                mail.setFromName(addr.getPersonal() == null ? "" : addr.getPersonal());
            }
            mail.setToAddrs(String.join(",", toList(message.getAllRecipients())));
            if (message.getSentDate() != null) {
                mail.setMailDate(OffsetDateTime.ofInstant(message.getSentDate().toInstant(), ZoneId.systemDefault()));
            }
            mail.setBody(textOf(message));
            mail.setHtmlBody(htmlOf(message));
        } catch (Exception ex) {
            log.debug("parse mail failed: {}", ex.getMessage());
        }
        mail.setFolder("收件箱");
        mail.setIsRead(0);
        mail.setIsStarred(0);
        mail.setLabel("");
        mail.setUid(uid);
        mail.setCreatedAt(OffsetDateTime.now());
        return mail;
    }

    private static java.util.List<String> toList(Address[] addresses) {
        java.util.List<String> out = new java.util.ArrayList<>();
        if (addresses != null) {
            for (Address a : addresses) {
                if (a instanceof InternetAddress ia) out.add(ia.getAddress());
            }
        }
        return out;
    }

    private static String textOf(Message message) throws Exception {
        Object content = message.getContent();
        if (content instanceof String text) return text;
        if (content instanceof Multipart multipart) {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < multipart.getCount(); i++) {
                BodyPart part = multipart.getBodyPart(i);
                if (part.getContentType().toLowerCase().contains("text/plain")) {
                    Object c = part.getContent();
                    if (c instanceof String s) sb.append(s);
                }
            }
            return sb.toString();
        }
        return "";
    }

    private static String htmlOf(Message message) throws Exception {
        Object content = message.getContent();
        if (content instanceof String text && message.getContentType() != null
                && message.getContentType().toLowerCase().contains("text/html")) {
            return text;
        }
        if (content instanceof Multipart multipart) {
            for (int i = 0; i < multipart.getCount(); i++) {
                BodyPart part = multipart.getBodyPart(i);
                if (part.getContentType().toLowerCase().contains("text/html")) {
                    Object c = part.getContent();
                    if (c instanceof String s) return s;
                }
            }
        }
        return "";
    }
}
