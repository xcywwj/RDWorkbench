package cloud.xcy.workbench.common.support;

import cloud.xcy.workbench.common.exception.BizException;
import org.junit.jupiter.api.Test;

import static org.assertj.core.api.Assertions.assertThatCode;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class UrlSafetyTest {

    @Test
    void aiBaseUrlMustBeHttps() {
        assertThatThrownBy(() -> UrlSafety.assertPublicHttps("http://1.1.1.1", "baseUrl"))
                .isInstanceOf(BizException.class);
    }

    @Test
    void aiBaseUrlMustNotPointToInternalAddress() {
        assertThatThrownBy(() -> UrlSafety.assertPublicHttps("https://127.0.0.1", "baseUrl"))
                .isInstanceOf(BizException.class);
        assertThatThrownBy(() -> UrlSafety.assertPublicHttps("https://10.1.2.3", "baseUrl"))
                .isInstanceOf(BizException.class);
        assertThatThrownBy(() -> UrlSafety.assertPublicHttps("https://169.254.169.254", "baseUrl"))
                .isInstanceOf(BizException.class);
    }

    @Test
    void publicHttpsIsAccepted() {
        assertThatCode(() -> UrlSafety.assertPublicHttps("https://1.1.1.1/api/v3", "baseUrl"))
                .doesNotThrowAnyException();
    }

    @Test
    void mailHostMustNotBeLoopback() {
        assertThatThrownBy(() -> UrlSafety.assertMailHost("127.0.0.1", "smtpHost"))
                .isInstanceOf(BizException.class);
        assertThatThrownBy(() -> UrlSafety.assertMailHost("localhost", "imapHost"))
                .isInstanceOf(BizException.class);
        assertThatCode(() -> UrlSafety.assertMailHost("imap.qq.com", "imapHost"))
                .doesNotThrowAnyException();
    }
}
