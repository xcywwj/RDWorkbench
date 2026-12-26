package cloud.xcy.workbench.common.api;

import lombok.Getter;

/**
 * 错误码分段：40xxx 业务，401xx 认证，403xx 权限，404xx 不存在，409xx 冲突，5xxxx 系统。
 */
@Getter
public enum ErrorCode {

    OK(0, "ok"),

    BAD_REQUEST(40000, "参数错误"),
    INVALID_STATE(40001, "当前状态不允许该操作"),

    UNAUTHORIZED(40100, "未登录或登录已过期"),
    LOGIN_FAILED(40101, "用户名或密码错误"),
    ACCOUNT_DISABLED(40102, "账号已被禁用"),
    LOGIN_TOO_MANY(40103, "登录失败次数过多，请稍后再试"),

    FORBIDDEN(40300, "无权访问该资源"),

    NOT_FOUND(40400, "资源不存在"),

    CONFLICT(40900, "数据已被修改，请刷新后重试"),
    DUPLICATED(40901, "数据已存在"),

    INTERNAL(50000, "服务器内部错误");

    private final int code;
    private final String message;

    ErrorCode(int code, String message) {
        this.code = code;
        this.message = message;
    }
}
