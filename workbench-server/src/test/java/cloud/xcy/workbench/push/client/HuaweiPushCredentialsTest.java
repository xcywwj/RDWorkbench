package cloud.xcy.workbench.push.client;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.Signature;
import java.security.spec.MGF1ParameterSpec;
import java.security.spec.PSSParameterSpec;
import java.time.Instant;
import java.util.Base64;
import java.util.HashMap;
import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class HuaweiPushCredentialsTest {

    private static final ObjectMapper JSON = new ObjectMapper();

    @Test
    void signsPs256JwtWithProjectLevelServiceAccount(@TempDir Path dir) throws Exception {
        KeyPair pair = KeyPairGenerator.getInstance("RSA").generateKeyPair();
        Path file = writeCredentials(dir, pair, "461323198429753184");
        HuaweiPushCredentials credentials = HuaweiPushCredentials.from(file);

        Instant now = Instant.ofEpochSecond(1_800_000_000L);
        String token = credentials.token(now);
        String[] parts = token.split("\\.");
        assertThat(parts).hasSize(3);

        JsonNode header = JSON.readTree(Base64.getUrlDecoder().decode(parts[0]));
        JsonNode payload = JSON.readTree(Base64.getUrlDecoder().decode(parts[1]));
        assertThat(header.path("alg").asText()).isEqualTo("PS256");
        assertThat(header.path("typ").asText()).isEqualTo("JWT");
        assertThat(header.path("kid").asText()).isEqualTo("test-kid");
        assertThat(payload.path("iss").asText()).isEqualTo("120337459");
        assertThat(payload.path("aud").asText())
                .isEqualTo("https://oauth-login.cloud.huawei.com/oauth2/v3/token");
        assertThat(payload.path("iat").asLong()).isEqualTo(now.getEpochSecond());
        assertThat(payload.path("exp").asLong()).isEqualTo(now.getEpochSecond() + 3600);

        Signature verifier = Signature.getInstance("RSASSA-PSS");
        verifier.setParameter(new PSSParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA256, 32, 1));
        verifier.initVerify(pair.getPublic());
        verifier.update((parts[0] + "." + parts[1]).getBytes(StandardCharsets.US_ASCII));
        assertThat(verifier.verify(Base64.getUrlDecoder().decode(parts[2]))).isTrue();
        assertThat(credentials.projectId()).isEqualTo("461323198429753184");
    }

    @Test
    void rejectsDeveloperLevelKeyWithoutProjectId(@TempDir Path dir) throws Exception {
        KeyPair pair = KeyPairGenerator.getInstance("RSA").generateKeyPair();
        Path file = writeCredentials(dir, pair, null);
        assertThatThrownBy(() -> HuaweiPushCredentials.from(file))
                .isInstanceOf(IllegalArgumentException.class)
                .hasMessageContaining("Missing service account identifier");
    }

    private static Path writeCredentials(Path dir, KeyPair pair, String projectId) throws Exception {
        String pem = "-----BEGIN PRIVATE KEY-----\n"
                + Base64.getMimeEncoder(64, "\n".getBytes(StandardCharsets.US_ASCII))
                .encodeToString(pair.getPrivate().getEncoded())
                + "\n-----END PRIVATE KEY-----\n";
        Map<String, Object> body = new HashMap<>();
        if (projectId != null) {
            body.put("project_id", projectId);
        }
        body.put("key_id", "test-kid");
        body.put("sub_account", "120337459");
        body.put("private_key", pem);
        Path file = dir.resolve("service-account.json");
        Files.writeString(file, JSON.writeValueAsString(body));
        return file;
    }
}
