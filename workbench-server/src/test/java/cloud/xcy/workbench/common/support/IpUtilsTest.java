package cloud.xcy.workbench.common.support;

import org.junit.jupiter.api.Test;
import org.springframework.mock.web.MockHttpServletRequest;

import static org.assertj.core.api.Assertions.assertThat;

class IpUtilsTest {

    @Test
    void spoofedForwardedForIsIgnoredForPublicClients() {
        MockHttpServletRequest request = new MockHttpServletRequest();
        request.setRemoteAddr("8.8.8.8");
        request.addHeader("X-Forwarded-For", "1.2.3.4");
        assertThat(IpUtils.clientIp(request)).isEqualTo("8.8.8.8");
    }

    @Test
    void forwardedForIsHonoredBehindLocalProxy() {
        MockHttpServletRequest request = new MockHttpServletRequest();
        request.setRemoteAddr("127.0.0.1");
        request.addHeader("X-Forwarded-For", "203.0.113.9, 127.0.0.1");
        assertThat(IpUtils.clientIp(request)).isEqualTo("203.0.113.9");
    }

    @Test
    void privateRemoteAddressIsTreatedAsProxy() {
        assertThat(IpUtils.isTrustedProxy("10.168.1.5")).isTrue();
        assertThat(IpUtils.isTrustedProxy("192.168.1.5")).isTrue();
        assertThat(IpUtils.isTrustedProxy("172.16.3.4")).isTrue();
        assertThat(IpUtils.isTrustedProxy("8.8.8.8")).isFalse();
    }
}
