package cloud.xcy.workbench.mail.crypto;

import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import org.springframework.util.StringUtils;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * 邮箱/AI/飞书凭据加密：AES-256-GCM，密钥由 WB_SECRET_KEY 派生。
 * <p>
 * 存储格式：
 * <ul>
 *   <li>{@code enc:v2:<kid>:base64(iv+ct)} —— 当前格式，kid 用于识别密钥版本；</li>
 *   <li>{@code enc:v1:base64(iv+ct)} —— 历史格式（无 kid），只能用 legacy 密钥解；</li>
 *   <li>无前缀 —— 迁移期明文，读取兼容，写入一定加密。</li>
 * </ul>
 * 未配置 WB_SECRET_KEY 时启动失败：不能再用源码里的公开默认密钥加密生产凭据。
 */
@Slf4j
@Component
public class CryptoService {

    private static final String PREFIX = "enc:";
    private static final String V2 = "enc:v2:";
    private static final String V1 = "enc:v1:";

    private final SecretKeySpec primaryKey;
    private final String primaryKid;
    /** 旧密钥，仅用于解密历史密文；解密后下次保存会自动改成新格式。 */
    private final SecretKeySpec legacyKey;

    public CryptoService(@Value("${wb.secret-key:}") String secret,
                         @Value("${wb.secret-key-legacy:}") String legacy) {
        if (!StringUtils.hasText(secret) || secret.trim().length() < 16) {
            throw new IllegalStateException(
                    "未配置 WB_SECRET_KEY（至少 16 位随机字符串）。生产环境必须设置在 workbench.env 中；"
                            + "禁止使用默认密钥加密邮箱/AI/飞书凭据。");
        }
        this.primaryKey = derive(secret);
        this.primaryKid = kid(secret);
        this.legacyKey = StringUtils.hasText(legacy) ? derive(legacy) : null;
    }

    private static SecretKeySpec derive(String secret) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256")
                    .digest(secret.getBytes(StandardCharsets.UTF_8));
            return new SecretKeySpec(digest, "AES");
        } catch (Exception ex) {
            throw new IllegalStateException("初始化加密密钥失败", ex);
        }
    }

    private static String kid(String secret) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256")
                    .digest(("kid:" + secret).getBytes(StandardCharsets.UTF_8));
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 4; i++) {
                sb.append(String.format("%02x", digest[i]));
            }
            return sb.toString();
        } catch (Exception ex) {
            return "00000000";
        }
    }

    public String encrypt(String plain) {
        if (plain == null || plain.isEmpty()) {
            return "";
        }
        try {
            byte[] iv = new byte[12];
            new SecureRandom().nextBytes(iv);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, primaryKey, new GCMParameterSpec(128, iv));
            byte[] cipherText = cipher.doFinal(plain.getBytes(StandardCharsets.UTF_8));
            byte[] out = new byte[iv.length + cipherText.length];
            System.arraycopy(iv, 0, out, 0, iv.length);
            System.arraycopy(cipherText, 0, out, iv.length, cipherText.length);
            return V2 + primaryKid + ":" + Base64.getEncoder().encodeToString(out);
        } catch (Exception ex) {
            throw new IllegalStateException("加密失败", ex);
        }
    }

    public String decrypt(String stored) {
        if (stored == null || stored.isEmpty()) {
            return "";
        }
        if (!stored.startsWith(PREFIX)) {
            // 迁移期明文：只读兼容，保存时会被重新加密
            return stored;
        }
        try {
            if (stored.startsWith(V2)) {
                int colon = stored.indexOf(':', V2.length());
                if (colon < 0) {
                    log.warn("密文格式非法，无法解密");
                    return "";
                }
                String kid = stored.substring(V2.length(), colon);
                String body = stored.substring(colon + 1);
                if (kid.equals(primaryKid)) {
                    return decryptWith(primaryKey, body);
                }
                // 历史 v1 迁移成 v2 后 kid 可能来自旧密钥：依次尝试 legacy / 当前密钥
                String plain = tryDecrypt(legacyKey, body);
                if (plain == null) {
                    plain = tryDecrypt(primaryKey, body);
                }
                if (plain == null) {
                    log.error("密文密钥版本 {} 与当前配置不匹配，请检查 WB_SECRET_KEY / WB_SECRET_KEY_LEGACY", kid);
                    return "";
                }
                return plain;
            }
            if (stored.startsWith(V1)) {
                // 历史上可能用当前 WB_SECRET_KEY 加密，也可能用旧的开发默认密钥
                String body = stored.substring(V1.length());
                String plain = tryDecrypt(legacyKey, body);
                if (plain == null) {
                    plain = tryDecrypt(primaryKey, body);
                }
                if (plain == null) {
                    log.error("v1 历史密文无法解密：请确认 WB_SECRET_KEY 与加密时一致");
                    return "";
                }
                return plain;
            }
            log.warn("未知的密文前缀，拒绝解密");
            return "";
        } catch (Exception ex) {
            log.warn("解密失败: {}", ex.getMessage());
            return "";
        }
    }

    private String tryDecrypt(SecretKeySpec key, String body) {
        if (key == null) {
            return null;
        }
        try {
            return decryptWith(key, body);
        } catch (Exception ex) {
            return null;
        }
    }

    private String decryptWith(SecretKeySpec key, String body) throws Exception {
        byte[] raw = Base64.getDecoder().decode(body);
        if (raw.length <= 12) {
            return "";
        }
        byte[] iv = new byte[12];
        System.arraycopy(raw, 0, iv, 0, 12);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, iv));
        byte[] plain = cipher.doFinal(raw, 12, raw.length - 12);
        return new String(plain, StandardCharsets.UTF_8);
    }

    /** 便于运维排查：当前密钥标识（不含密钥本身）。 */
    public Map<String, Object> keyInfo() {
        Map<String, Object> info = new LinkedHashMap<>();
        info.put("primaryKid", primaryKid);
        info.put("legacyConfigured", legacyKey != null);
        return info;
    }
}
