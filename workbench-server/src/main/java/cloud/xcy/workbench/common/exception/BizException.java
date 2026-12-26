package cloud.xcy.workbench.common.exception;

import cloud.xcy.workbench.common.api.ErrorCode;
import lombok.Getter;

/**
 * 业务异常：由全局异常处理器转成统一响应，不打印堆栈（非系统故障）。
 */
@Getter
public class BizException extends RuntimeException {

    private final int code;

    public BizException(ErrorCode errorCode) {
        super(errorCode.getMessage());
        this.code = errorCode.getCode();
    }

    public BizException(ErrorCode errorCode, String message) {
        super(message);
        this.code = errorCode.getCode();
    }

    public static BizException notFound(String what) {
        return new BizException(ErrorCode.NOT_FOUND, what + "不存在");
    }
}
