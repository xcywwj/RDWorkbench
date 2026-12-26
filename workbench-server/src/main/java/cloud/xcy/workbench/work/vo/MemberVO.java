package cloud.xcy.workbench.work.vo;

import cloud.xcy.workbench.work.domain.Member;

import java.time.OffsetDateTime;

public record MemberVO(Long id, String name, String role, String email, String status, Integer load,
                       String note, OffsetDateTime updatedAt) {

    public static MemberVO from(Member entity) {
        return new MemberVO(entity.getId(), entity.getName(), entity.getRole(), entity.getEmail(),
                entity.getStatus(), entity.getLoad(), entity.getNote(), entity.getUpdatedAt());
    }
}
