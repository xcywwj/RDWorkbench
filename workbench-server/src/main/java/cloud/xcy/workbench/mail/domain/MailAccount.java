package cloud.xcy.workbench.mail.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("mail_account")
public class MailAccount {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private String provider;
    private String address;
    private String displayName;
    private Integer enabled;
    private String imapHost;
    private Integer imapPort;
    private Integer imapTls;
    private String imapUser;
    private String imapPassEnc;
    private String smtpHost;
    private Integer smtpPort;
    private Integer smtpTls;
    private String smtpUser;
    private String smtpPassEnc;
    private Integer syncLimit;
    private OffsetDateTime lastSync;
    private String lastError;
    private String lastUid;
    private OffsetDateTime createdAt;
}
