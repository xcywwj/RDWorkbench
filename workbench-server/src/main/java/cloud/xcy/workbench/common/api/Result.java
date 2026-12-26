package cloud.xcy.workbench.common.api;

import cloud.xcy.workbench.common.support.RequestIds;

/**
 * 统一响应体。所有 HTTP 接口只返回该结构，避免前端按接口写不同解析。
 */
public record Result<T>(int code, String message, T data, String requestId) {

    public static <T> Result<T> ok(T data) {
        return new Result<>(0, "ok", data, RequestIds.current());
    }

    public static Result<Void> ok() {
        return ok(null);
    }

    public static <T> Result<T> fail(int code, String message) {
        return new Result<>(code, message, null, RequestIds.current());
    }

    public static <T> Result<T> fail(ErrorCode errorCode) {
        return fail(errorCode.getCode(), errorCode.getMessage());
    }
}
