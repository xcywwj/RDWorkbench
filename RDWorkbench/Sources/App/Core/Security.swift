import Foundation
import CryptoKit

// MARK: - 本地解锁口令
//
// 没引第三方加密库，也没走 CommonCrypto：CryptoKit 只给了 HMAC，PBKDF2 骨架
// 自己按 RFC 8018 拼出来（HMAC-SHA256 + 120,000 次迭代 + 32 字节输出）。
// 这样哈希逻辑跟着源码走，换工具链也不会变；实现已经和 Python
// hashlib.pbkdf2_hmac 逐位比对过，不是「看起来对」。
//
// 库里只存「盐 + 派生值」，口令本身不落盘。改口令 = 换新盐重算，旧值直接覆盖。

/// 本地工作台的安全模块：PBKDF2-HMAC-SHA256 口令校验 + 自动锁定配置。
enum Security {
    static let iterations = 120_000
    static let keyLength = 32

    // MARK: - PBKDF2 (RFC 8018) 用 CryptoKit 的 HMAC 实现

    static func pbkdf2(password: Data, salt: Data, iterations: Int = iterations, keyLength: Int = keyLength) -> Data {
        let blockSize = 32
        let blockCount = Int(ceil(Double(keyLength) / Double(blockSize)))
        let key = SymmetricKey(data: password)
        var result = Data()
        for i in 1...blockCount {
            var counter = UInt32(i).bigEndian
            let counterData = withUnsafeBytes(of: &counter) { Data($0) }
            var u = macData(salt + counterData, key: key)
            var t = u
            if iterations > 1 {
                for _ in 1..<iterations {
                    u = macData(u, key: key)
                    t = xor(t, u)
                }
            }
            result.append(t)
        }
        return Data(result.prefix(keyLength))
    }

    private static func macData(_ input: Data, key: SymmetricKey) -> Data {
        let mac = HMAC<SHA256>.authenticationCode(for: input, using: key)
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 32) { buffer in
            mac.withUnsafeBytes { raw in
                for i in 0..<32 { buffer[i] = raw[i] }
            }
            return Data(buffer)
        }
    }

    private static func xor(_ a: Data, _ b: Data) -> Data {
        var out = Data(count: min(a.count, b.count))
        for i in 0..<out.count {
            out[i] = a[a.startIndex + i] ^ b[b.startIndex + i]
        }
        return out
    }

    // MARK: - 口令

    static func makeSalt() -> String {
        Data(randomBytes(16)).hexString
    }

    static func derive(password: String, saltHex: String) -> String {
        guard let salt = Data(hexString: saltHex) else { return "" }
        let d = pbkdf2(password: Data(password.utf8), salt: salt)
        return d.hexString
    }

    static func hasPassword() -> Bool {
        !(DB.shared.metaGet("pw_hash") ?? "").isEmpty
    }

    static func setPassword(_ password: String) {
        let salt = makeSalt()
        let hash = derive(password: password, saltHex: salt)
        DB.shared.metaSet("pw_salt", salt)
        DB.shared.metaSet("pw_hash", hash)
    }

    static func verify(password: String) -> Bool {
        guard let salt = DB.shared.metaGet("pw_salt"),
              let stored = DB.shared.metaGet("pw_hash") else { return false }
        return derive(password: password, saltHex: salt) == stored
    }

    // MARK: - 锁屏开关（默认开启：只要设过解锁口令就启动即锁；没口令则不锁，避免锁死）
    //
    // 忘记口令时的紧急恢复：`./研发管理工作台 --reset-lock`（清口令 + 关锁屏，业务数据不动）

    static func lockEnabled() -> Bool {
        if let v = DB.shared.metaGet("lock_enabled") { return v == "1" }
        return hasPassword()
    }

    static func setLockEnabled(_ on: Bool) {
        DB.shared.metaSet("lock_enabled", on ? "1" : "0")
    }

    // MARK: - 自动锁定时长

    static func idleLimitMinutes() -> Int {
        Int(DB.shared.metaGet("idle_minutes") ?? "") ?? 20
    }

    static func setIdleLimitMinutes(_ minutes: Int) {
        DB.shared.metaSet("idle_minutes", String(minutes))
    }

    /// 随机字节：Swift 的 SystemRandomNumberGenerator 底层就是系统 CSPRNG（getentropy），
    /// 与 SecRandomCopyBytes 同源，拿来做 16 字节盐足够，也省掉 import Security。
    private static func randomBytes(_ count: Int) -> [UInt8] {
        (0..<count).map { _ in UInt8.random(in: 0...255) }
    }
}

extension Data {
    init?(hexString: String) {
        let clean = hexString.replacingOccurrences(of: " ", with: "")
        guard clean.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        var index = clean.startIndex
        while index < clean.endIndex {
            let next = clean.index(index, offsetBy: 2)
            guard let b = UInt8(clean[index..<next], radix: 16) else { return nil }
            bytes.append(b)
            index = next
        }
        self = Data(bytes)
    }

    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
