import Foundation
import CryptoKit

/// 第三方凭据的静态加密（AES-GCM）+ 旧明文自动迁移。
///
/// 为什么用「本机密钥文件 + AES-GCM」而不是钥匙串：
/// 本应用是 ad-hoc 签名、几乎每次 build.sh 都会重建，而钥匙串条目的访问控制绑定 cdhash，
/// 重建后每次读凭据都会弹「允许访问钥匙串」，且所有无 UI 自检（--mail-sync-now / --ai-smoke /
/// --feishu-smoke / --chief-smoke）会因为无法交互而失败。所以改用本方案：
///
///   · 库里只存密文（`enc:v1:<base64>`），备份包里也是密文
///   · 密钥在 ~/Library/Application Support/RDWorkbench_lw/vault.key（0600），不进备份包
///     → 备份文件可以放心拷走/发给别人，换机恢复后凭据需要重新填一次
///   · 同机恢复备份、同机 rebuild 都能正常解密
///
/// 防护目标是「数据库文件 / 备份包被复制、被同步到网盘后泄露」这一类，
/// 不是「本机账号已被攻破」——后者任何本地加密都挡不住，钥匙串也一样。
enum SecretVault {
    static let prefix = "enc:v1:"

    /// 走加密的 meta 键（其余 meta 明文，都是配置而非凭据）
    static let metaKeys: Set<String> = ["ai_api_key", "feishu_app_secret"]

    private static let aad = Data("rdworkbench.vault.v1".utf8)
    private static let keyLock = NSLock()
    private static var cachedKey: SymmetricKey?

    // MARK: - 对外

    static func isSealed(_ s: String) -> Bool { s.hasPrefix(prefix) }

    /// 加密。空串原样返回；已加密的不重复加密。
    /// 密钥不可用时保留明文并打日志（功能优先，行为等同加固前，不会把数据写坏）。
    static func seal(_ plain: String) -> String {
        if plain.isEmpty || isSealed(plain) { return plain }
        guard let key = key() else {
            print("[SecretVault] 密钥不可用，凭据按明文写入（请检查磁盘权限）")
            return plain
        }
        do {
            let box = try AES.GCM.seal(Data(plain.utf8), using: key, authenticating: aad)
            guard let combined = box.combined else { return plain }
            return prefix + combined.base64EncodedString()
        } catch {
            print("[SecretVault] 加密失败：\(error.localizedDescription)")
            return plain
        }
    }

    /// 解密。非密文（含空串/老明文）原样返回，方便渐进迁移。
    static func open(_ stored: String) -> String {
        guard isSealed(stored) else { return stored }
        let body = String(stored.dropFirst(prefix.count))
        guard let raw = Data(base64Encoded: body),
              let key = key(),
              let box = try? AES.GCM.SealedBox(combined: raw),
              let plain = try? AES.GCM.open(box, using: key, authenticating: aad)
        else {
            print("[SecretVault] 密文解不开（密钥文件丢失或换了机器），请在设置里重新填写该凭据")
            return ""
        }
        return String(decoding: plain, as: UTF8.self)
    }

    // MARK: - 密钥文件

    private static func baseDir() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("RDWorkbench_lw", isDirectory: true)
    }

    static var keyPath: String { baseDir().appendingPathComponent("vault.key").path }

    private static func key() -> SymmetricKey? {
        // 静态缓存会被多个线程同时读（飞书/定时任务/AI 回调），加锁避免数据竞争
        keyLock.lock(); defer { keyLock.unlock() }
        if let k = cachedKey { return k }
        let fm = FileManager.default
        let dir = baseDir()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

        let url = dir.appendingPathComponent("vault.key")
        if let data = try? Data(contentsOf: url), data.count == 32 {
            let k = SymmetricKey(data: data)
            cachedKey = k
            return k
        }

        // 首次运行：生成 32 字节随机密钥，0600 落盘（withoutOverwriting 防止两个进程同时首启时互相覆盖密钥）
        let fresh = SymmetricKey(size: .bits256)
        let bytes = fresh.withUnsafeBytes { Data($0) }
        try? bytes.write(to: url, options: .withoutOverwriting)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        guard let data = try? Data(contentsOf: url), data.count == 32 else {
            print("[SecretVault] 无法写入密钥文件：\(url.path)")
            return nil
        }
        let k = SymmetricKey(data: data)
        cachedKey = k
        return k
    }
}
