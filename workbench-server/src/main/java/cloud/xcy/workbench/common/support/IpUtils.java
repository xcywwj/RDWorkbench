package cloud.xcy.workbench.common.support;

import jakarta.servlet.http.HttpServletRequest;

import java.net.InetAddress;

/**
 * 客户端 IP 解析。
 * 只有请求来自本机/内网（可信代理）时才采信 X-Forwarded-For，
 * 否则公网客户端可以随意伪造该头，绕过按 IP 的限流并污染审计日志。
 */
public final class IpUtils {

    private IpUtils() {
    }

    public static String clientIp(HttpServletRequest request) {
        String remote = request.getRemoteAddr();
        if (isTrustedProxy(remote)) {
            String forwarded = request.getHeader("X-Forwarded-For");
            if (forwarded != null && !forwarded.isBlank()) {
                int comma = forwarded.indexOf(',');
                String first = (comma > 0 ? forwarded.substring(0, comma) : forwarded).trim();
                if (!first.isEmpty() && first.length() <= 64) {
                    return first;
                }
            }
            String realIp = request.getHeader("X-Real-IP");
            if (realIp != null && !realIp.isBlank() && realIp.trim().length() <= 64) {
                return realIp.trim();
            }
        }
        return remote == null ? "" : remote;
    }

    /** 回环、内网、链路本地视为可信代理来源。 */
    static boolean isTrustedProxy(String ip) {
        if (ip == null || ip.isBlank()) {
            return false;
        }
        try {
            InetAddress address = InetAddress.getByName(ip);
            return address.isLoopbackAddress()
                    || address.isSiteLocalAddress()
                    || address.isLinkLocalAddress()
                    || address.isAnyLocalAddress();
        } catch (Exception ex) {
            return false;
        }
    }
}
