import Foundation

// MARK: - 飞书长连接的帧编解码（pbbp2.Frame）
//
// 飞书长连接上跑的是 protobuf，但整条链路只用一种消息（pbbp2.Frame），
// 字段掰着手指能数完。为了 9 个字段引一个 protobuf 运行时太重，这里手写一份
// 「够用即止」的编解码：只实现 varint 和 length-delimited 两种 wire type，
// 未知字段直接跳过——服务端以后加字段也不会把老客户端搞崩。
//
// 注意 headers 是嵌套子消息，必须用自己的游标解析。这里以前踩过坑：
// 复用了外层游标，导致 key/value 全解析成空串、最后 6 个空 key 让
// Dictionary(uniqueKeysWithValues:) 直接 trap。改这段先看 decode 里的注释。
//
// 这个文件不依赖任何飞书业务逻辑，换协议/排查线路问题时只看这里。

// MARK: pbbp2 Frame 编解码（最小实现，够用即可）

struct FSFrame {
    var seqID: UInt64 = 0
    var logID: UInt64 = 0
    var service: Int32 = 0
    var method: Int32 = 0            // 0=CONTROL 1=DATA
    var headers: [(String, String)] = []
    var payload: Data = Data()

    // --- encode ---
    func encoded() -> Data {
        var out = Data()
        putVarint(&out, field: 1, value: seqID)
        putVarint(&out, field: 2, value: logID)
        putVarint(&out, field: 3, value: UInt64(bitPattern: Int64(service)))
        putVarint(&out, field: 4, value: UInt64(bitPattern: Int64(method)))
        for (k, v) in headers {
            var h = Data()
            putString(&h, field: 1, value: k)
            putString(&h, field: 2, value: v)
            putBytes(&out, field: 5, value: h)
        }
        if !payload.isEmpty { putBytes(&out, field: 8, value: payload) }
        return out
    }

    private func putVarint(_ out: inout Data, field: Int, value: UInt64) {
        out.append(UInt8(field << 3 | 0))
        var v = value
        while true {
            let b = UInt8(v & 0x7F)
            v >>= 7
            out.append(v == 0 ? b : (b | 0x80))
            if v == 0 { break }
        }
    }
    private func putString(_ out: inout Data, field: Int, value: String) {
        putBytes(&out, field: field, value: Data(value.utf8))
    }
    private func putBytes(_ out: inout Data, field: Int, value: Data) {
        out.append(UInt8(field << 3 | 2))
        var len = value.count
        while true {
            let b = len & 0x7F
            len >>= 7
            out.append(len == 0 ? UInt8(b) : UInt8(b | 0x80))
            if len == 0 { break }
        }
        out.append(value)
    }

    // --- decode ---
    static func decode(_ data: Data) -> FSFrame? {
        var f = FSFrame()
        var i = 0
        let bytes = [UInt8](data)
        while i < bytes.count {
            guard let tag = readVarint(bytes, &i) else { return nil }
            let field = Int(tag >> 3), wt = Int(tag & 7)
            switch (field, wt) {
            case (1, 0): f.seqID = readVarint(bytes, &i) ?? 0
            case (2, 0): f.logID = readVarint(bytes, &i) ?? 0
            case (3, 0): f.service = Int32(bitPattern: UInt32(truncatingIfNeeded: readVarint(bytes, &i) ?? 0))
            case (4, 0): f.method = Int32(bitPattern: UInt32(truncatingIfNeeded: readVarint(bytes, &i) ?? 0))
            case (5, 2):
                guard let len = readVarint(bytes, &i) else { return nil }
                let n = Int(clamping: len)
                guard i + n <= bytes.count else { return nil }
                // 关键：headers 是子消息，必须在自己的字节上解析。
                // 历史 bug：这里复用了外层 bytes 的游标，导致 key/value 全解析为空字符串
                // （进而 6 个空 key 让 Dictionary(uniqueKeysWithValues:) trap 崩溃）。
                let sub = Array(bytes[i..<i+n])
                i += n
                var key = "", val = ""
                var k = 0
                while k < sub.count {
                    guard let t2 = readVarint(sub, &k) else { break }
                    let f2 = Int(t2 >> 3), w2 = Int(t2 & 7)
                    guard w2 == 2, let l2 = readVarint(sub, &k) else { break }
                    let n2 = Int(clamping: l2)
                    guard k + n2 <= sub.count else { break }
                    let s = String(bytes: sub[k..<k+n2], encoding: .utf8) ?? ""
                    k += n2
                    if f2 == 1 { key = s } else if f2 == 2 { val = s }
                }
                f.headers.append((key, val))
            case (6, 2), (7, 2), (9, 2):
                guard let len = readVarint(bytes, &i) else { return nil }
                // len 是 UInt64：损坏/恶意帧可以声明一个超大长度，Int(len) 或加法会整数溢出直接 trap。
                // clamping + 越界检查后再跳。
                let n = Int(clamping: len)
                guard i + n <= bytes.count else { return nil }
                i += n   // payload_encoding / payload_type / LogIDNew，忽略
            case (8, 2):
                guard let len = readVarint(bytes, &i) else { return nil }
                let n = Int(clamping: len)
                guard i + n <= bytes.count else { return nil }
                f.payload = Data(bytes[i..<i+n])
                i += n
            default:
                // 未知字段：跳过或忽略
                switch wt {
                case 0: _ = readVarint(bytes, &i)
                case 2:
                    guard let len = readVarint(bytes, &i) else { return nil }
                    let n = Int(clamping: len)
                    guard i + n <= bytes.count else { return nil }
                    i += n
                default: return nil
                }
            }
        }
        return f
    }

    /// 从任意字节数组读一个 varint（headers 子消息与外层帧共用）
    private static func readVarint(_ b: [UInt8], _ i: inout Int) -> UInt64? {
        var v: UInt64 = 0, shift: UInt64 = 0
        while i < b.count {
            let byte = b[i]; i += 1
            v |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return v }
            shift += 7
            if shift > 63 { return nil }
        }
        return nil
    }
}
