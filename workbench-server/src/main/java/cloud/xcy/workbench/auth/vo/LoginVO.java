package cloud.xcy.workbench.auth.vo;

public record LoginVO(String token, long expiresIn, UserVO user) {
}
