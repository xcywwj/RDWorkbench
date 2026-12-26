package cloud.xcy.workbench.push.client;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyFactory;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.spec.MGF1ParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.PSSParameterSpec;
import java.time.Instant;
import java.util.Base64;
import java.util.Map;

record HuaweiPushCredentials(String projectId, String keyId, String issuer, PrivateKey key) {
    private static final ObjectMapper JSON = new ObjectMapper();
    private static final Base64.Encoder BASE64 = Base64.getUrlEncoder().withoutPadding();

    static HuaweiPushCredentials from(Path path) throws Exception {
        try (var input = Files.newInputStream(path)) {
            JsonNode node = JSON.readTree(input);
            String pem = node.path("private_key").asText()
                    .replace("-----BEGIN PRIVATE KEY-----", "")
                    .replace("-----END PRIVATE KEY-----", "");
            byte[] der = Base64.getMimeDecoder().decode(pem);
            PrivateKey key = KeyFactory.getInstance("RSA").generatePrivate(new PKCS8EncodedKeySpec(der));
            String project = node.path("project_id").asText();
            String keyId = node.path("key_id").asText();
            String issuer = node.path("sub_account").asText();
            if (project.isBlank() || keyId.isBlank() || issuer.isBlank()) {
                throw new IllegalArgumentException("Missing service account identifier");
            }
            return new HuaweiPushCredentials(project, keyId, issuer, key);
        }
    }

    String token(Instant now) throws Exception {
        long issued = now.getEpochSecond();
        String header = BASE64.encodeToString(JSON.writeValueAsBytes(Map.of("kid", keyId, "typ", "JWT", "alg", "PS256")));
        String payload = BASE64.encodeToString(JSON.writeValueAsBytes(Map.of(
                "iss", issuer, "aud", "https://oauth-login.cloud.huawei.com/oauth2/v3/token",
                "iat", issued, "exp", issued + 3600)));
        String input = header + "." + payload;
        Signature signer = Signature.getInstance("RSASSA-PSS");
        signer.setParameter(new PSSParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA256, 32, 1));
        signer.initSign(key);
        signer.update(input.getBytes(StandardCharsets.US_ASCII));
        return input + "." + BASE64.encodeToString(signer.sign());
    }
}
