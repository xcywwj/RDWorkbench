package cloud.xcy.workbench.mail.domain;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Getter;
import lombok.Setter;

import java.time.OffsetDateTime;

@Getter
@Setter
@TableName("mails")
public class Mail {
    @TableId(type = IdType.AUTO)
    private Long id;
    private Long orgId;
    private Long accountId;
    private String subject;
    private String fromName;
    private String fromAddr;
    private String toAddrs;
    private OffsetDateTime mailDate;
    private String body;
    private String htmlBody;
    private String folder;
    private Integer isRead;
    private Integer isStarred;
    private String label;
    private String uid;
    private OffsetDateTime createdAt;
}
