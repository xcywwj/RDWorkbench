package cloud.xcy.workbench.common.support;

import org.slf4j.MDC;

import java.util.UUID;

/**
 * 请求链路标识：由 RequestIdFilter 写入 MDC，响应体与响应头共用同一个值。
 */
public final class RequestIds {

    public static final String MDC_KEY = "requestId";
    public static final String HEADER = "X-Request-Id";

    private RequestIds() {
    }

    public static String newId() {
        return UUID.randomUUID().toString().substring(0, 8);
    }

    public static String current() {
        String value = MDC.get(MDC_KEY);
        return value == null ? "-" : value;
    }
}
