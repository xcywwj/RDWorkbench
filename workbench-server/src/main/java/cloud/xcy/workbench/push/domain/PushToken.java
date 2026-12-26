package cloud.xcy.workbench.push.domain;

import lombok.Data;

import java.time.OffsetDateTime;

@Data
public class PushToken {
    private Long id;
    private Long orgId;
    private Long userId;
    private String deviceId;
    private String token;
    private String platform;
    private Integer enabled;
    private OffsetDateTime createdAt;
    private OffsetDateTime updatedAt;
}
