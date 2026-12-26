package cloud.xcy.workbench.mail.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("mail_draft")
public class MailDraft {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private Long accountId;
    private String toAddr;
    private String subject;
    private String body;
    private String tone;
    private String status;
    private OffsetDateTime createdAt;
}
