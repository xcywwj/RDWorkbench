package cloud.xcy.workbench.common.support;

import cloud.xcy.workbench.common.api.ErrorCode;
import cloud.xcy.workbench.common.exception.BizException;

import java.net.InetAddress;
import java.net.URI;
import java.util.Locale;

/**
 * 用户可填地址的安全校验，降低 SSRF 面。
 */
public final class UrlSafety {

    private UrlSafety() {
    }

    /**
     * AI base-url：只允许 https + 公网地址。防止把服务端当代理打内网/云元数据，
     * 也防止把组织已存 API Key 发到攻击者域名。
     */
    public static void assertPublicHttps(String url, String field) {
        if (url == null || url.isBlank()) {
            return;
        }
        URI uri;
        try {
            uri = URI.create(url.trim());
        } catch (Exception ex) {
            throw new BizException(ErrorCode.BAD_REQUEST, field + " 不是合法 URL");
        }
        if (!"https".equalsIgnoreCase(uri.getScheme())) {
            throw new BizException(ErrorCode.BAD_REQUEST, field + " 必须使用 https");
        }
        if (uri.getHost() == null || uri.getHost().isBlank()) {
            throw new BizException(ErrorCode.BAD_REQUEST, field + " 缺少主机名");
        }
        assertNotInternal(uri.getHost(), field);
    }

    /**
     * 邮件服务器地址：禁止回环/私网/链路本地/云元数据地址，避免把服务端当内网探测器。
     * 若以后确实要接内网自建邮件服务器，再单独加白名单，不要整体放开。
     */
    public static void assertMailHost(String host, String field) {
        if (host == null || host.isBlank()) {
            return;
        }
        String trimmed = host.trim().toLowerCase(Locale.ROOT);
        if (trimmed.equals("localhost") || trimmed.endsWith(".localhost")) {
            throw new BizException(ErrorCode.BAD_REQUEST, field + " 不允许指向本机");
        }
        try {
            for (InetAddress address : InetAddress.getAllByName(trimmed)) {
                if (address.isLoopbackAddress() || address.isSiteLocalAddress()
                        || address.isLinkLocalAddress() || address.isMulticastAddress()
                        || address.isAnyLocalAddress()) {
                    throw new BizException(ErrorCode.BAD_REQUEST, field + " 不允许指向本机/内网地址");
                }
            }
        } catch (BizException ex) {
            throw ex;
        } catch (Exception ex) {
            // 解析失败交给后续连接报错，不在这里吞掉
        }
    }

    public static void assertPort(Integer port, String field) {
        if (port == null) {
            return;
        }
        if (port < 1 || port > 65535) {
            throw new BizException(ErrorCode.BAD_REQUEST, field + " 端口非法");
        }
    }

    private static void assertNotInternal(String host, String field) {
        try {
            for (InetAddress address : InetAddress.getAllByName(host)) {
                if (address.isLoopbackAddress() || address.isSiteLocalAddress()
                        || address.isLinkLocalAddress() || address.isMulticastAddress()
                        || address.isAnyLocalAddress()) {
                    throw new BizException(ErrorCode.BAD_REQUEST, field + " 不允许指向内网地址");
                }
                byte[] raw = address.getAddress();
                // 云厂商元数据地址 169.254.169.254 已被 link-local 覆盖；这里再挡 CGNAT 100.64/10
                if (raw.length == 4 && (raw[0] & 0xFF) == 100 && (raw[1] & 0xC0) == 64) {
                    throw new BizException(ErrorCode.BAD_REQUEST, field + " 不允许指向保留地址");
                }
            }
        } catch (BizException ex) {
            throw ex;
        } catch (Exception ex) {
            throw new BizException(ErrorCode.BAD_REQUEST, field + " 无法解析");
        }
    }
}
