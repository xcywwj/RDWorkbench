package cloud.xcy.workbench.auth.vo;

import cloud.xcy.workbench.auth.domain.SysUser;

import java.util.List;

public record UserVO(Long id, String username, String nickname, String avatar, Long orgId, List<String> roles) {

    public static UserVO of(SysUser user, List<String> roles) {
        return new UserVO(user.getId(), user.getUsername(), user.getNickname(), user.getAvatar(),
                user.getOrgId(), roles);
    }
}
