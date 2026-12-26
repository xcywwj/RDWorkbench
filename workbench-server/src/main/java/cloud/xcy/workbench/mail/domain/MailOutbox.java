package cloud.xcy.workbench.mail.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("mail_outbox")
public class MailOutbox {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private Long draftId;
    private Long accountId;
    private String toAddr;
    private String subject;
    private String body;
    private OffsetDateTime sendAt;
    private String status;
    private OffsetDateTime createdAt;
}
