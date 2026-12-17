import Foundation
import CommonCrypto

struct ToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension Data {
    func unsignedBE32(at index: Int) -> Int {
        self[index..<(index + 4)].reduce(0) { ($0 << 8) | Int($1) }
    }

    init(hexString: String) throws {
        let codes = Array(hexString.utf8)
        guard !codes.isEmpty, codes.count % 2 == 0 else { throw ToolError("文件中的编码字段不完整。") }
        self.init(capacity: codes.count / 2)
        func nibble(_ v: UInt8) throws -> UInt8 {
            switch v {
            case 48...57: return v - 48
            case 65...70: return v - 55
            case 97...102: return v - 87
            default: throw ToolError("文件中的编码字段损坏。")
            }
        }
        for i in stride(from: 0, to: codes.count, by: 2) {
            try append((nibble(codes[i]) << 4) | nibble(codes[i + 1]))
        }
    }
}

enum EV4Format {
    static let footerSize = 2048
    static let blockSize = 1 << 20

    // The legacy writer truncates UTF-8 bytes, including partial multibyte scalars.
    static func normalized(_ bytes: [UInt8], version: Int) throws -> [UInt8] {
        guard !bytes.isEmpty else { throw ToolError("文件缺少必要的解码信息。") }
        if bytes.count >= 16 { return Array(bytes.prefix(16)) }
        let total = bytes.reduce(0) { $0 + Int($1) }
        var previous = bytes.count
        var result = bytes
        for i in 0..<(16 - bytes.count) {
            if version == 100 {
                result.append(bytes[i % bytes.count])
            } else {
                previous = (total + previous) % 94 + 33
                result.append(UInt8(previous))
            }
        }
        return result
    }

    static func decryptAES(_ data: Data, key: [UInt8]) throws -> Data {
        guard key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES256,
              !data.isEmpty, data.count % kCCBlockSizeAES128 == 0 else {
            throw ToolError("EV4 数据块长度异常。")
        }
        let length = data.count
        var result = Data(count: length)
        var written = 0
        let status = result.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                key.withUnsafeBytes { k in
                    CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionECBMode), k.baseAddress, k.count, nil,
                            src.baseAddress, length, dst.baseAddress, length, &written)
                }
            }
        }
        guard status == kCCSuccess, written == length else { throw ToolError("解码数据块失败。") }
        return result
    }

    static func hash(_ string: String) -> UInt32 {
        var value: UInt32 = 0
        for scalar in string.unicodeScalars {
            value = (value << 4) &+ scalar.value
            let high = value & 0xf0000000
            value ^= high >> 24
            value &= ~high
        }
        return value
    }

    static func mask3(_ hash: UInt32) -> [UInt8] {
        let n = Int(hash)
        var words = [(n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 65535, (n + 2) & 255]
        let average = words.reduce(0, +) >> 2
        for i in 0..<4 where words[i] == 0 {
            words[i] = ((i == 0 ? 0 : words[i-1]) + 1 + average) & 255
        }
        return words.map { UInt8(truncatingIfNeeded: $0) }
    }

    // Each 1 MiB unit in the original converter starts with a fresh feedback state.
    static func decodeBlock(_ data: Data, type: Int, key: [UInt8], hash: UInt32) throws -> Data {
        if type == 4 {
            let aligned = data.count & ~15
            var result = aligned == 0 ? Data() : try decryptAES(data.prefix(aligned), key: key)
            for byte in data.dropFirst(aligned) { result.append(byte ^ 54) }
            return result
        }
        let n = Int(hash)
        var mask: [UInt8]
        switch type {
        case 1: mask = [UInt8(n % 250 + 2)]
        case 2:
            let base = ((n & 255) + (n >> 24) + ((n >> 16) & 255) + ((n >> 8) & 65535)) % 245
            mask = (0..<8).map { UInt8(base + $0) }
        case 3: mask = mask3(hash)
        default: throw ToolError("暂不支持这种 EV4 编码（类型 \(type)）。")
        }
        var result = data
        let last = mask.count - 1
        result.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for i in bytes.indices {
                let v = mask[i & last], b = bytes[i]
                if type == 2 { mask[i & last] = b }
                bytes[i] = (b &- v) ^ v
            }
        }
        return result
    }

    // Bound parsing to the two small footer records. Ignore the writer's random filler.
    static func fields(_ data: Data) -> [String: String] {
        var values: [String: String] = [:]
        for item in data.prefix(while: { $0 != 0 }).split(separator: 124) {
            guard let colon = item.firstIndex(of: 58),
                  let name = String(data: item[..<colon], encoding: .utf8),
                  let value = String(data: item[item.index(after: colon)...], encoding: .utf8),
                  values[name] == nil else { continue }
            values[name] = value
        }
        return values
    }

    static func metadata(_ footer: Data) throws -> [String: String] {
        guard footer.count == footerSize else { throw ToolError("文件太小，缺少 EV4 尾部信息。") }
        let count = footer.unsignedBE32(at: 133)
        guard count > 0, count <= footerSize - 137 else {
            throw ToolError("无法识别 EV4 尾部信息，文件可能不完整或版本不受支持。")
        }
        var payload = footer.subdata(in: 137..<(137 + count))
        if payload.count % 16 != 0 {
            let pad = 16 - payload.count % 16
            payload.append(Data(repeating: UInt8(pad), count: pad))
        }
        let header = Int(footer[0])
        let labels = ["cn.ieway_ifenlan.com", "ieway_ifenlan.com.cn"]
        for i in (header > 102 ? [0, 1] : [1, 0]) {
            let key = try normalized(Array(labels[i].utf8), version: header)
            let values = fields(try decryptAES(payload, key: key))
            if values["tag"] == "www.ieway.cn", values["version"] != nil,
               values["enctype"] != nil, values["passwd"] != nil { return values }
        }
        throw ToolError("无法识别 EV4 元数据，请确认文件完整且属于兼容的 EV4 格式。")
    }

    static func mediaKey(_ encoded: String, version: Int) throws -> String {
        let envelope = try Data(hexString: encoded)
        guard envelope.count >= 20 else { throw ToolError("EV4 文件的编码信息不完整。") }
        let n = envelope.unsignedBE32(at: 0)
        guard n > 0, n % 16 == 0, n <= envelope.count - 4 else {
            throw ToolError("EV4 文件的编码信息长度无效。")
        }
        let key = try normalized(Array("fenlan==ieway".utf8), version: version)
        let bytes = try decryptAES(envelope.subdata(in: 4..<(4 + n)), key: key)
        guard let value = String(data: bytes.prefix(while: { $0 != 0 }), encoding: .utf8), !value.isEmpty
        else { throw ToolError("无法读取该版本的媒体编码信息。") }
        return value
    }
}

struct EV4Info {
    let version: Int
    let type: Int
    let mediaBytes: UInt64
    let width: Int?
    let height: Int?
    let seconds: Double?

    var summary: String {
        var words = ["版本 \(version)", "类型 \(type)"]
        if let w = width, let h = height { words.append("\(w) × \(h)") }
        if let s = seconds { words.append(durationText(s)) }
        words.append(ByteCountFormatter.string(fromByteCount: Int64(clamping: mediaBytes), countStyle: .file))
        return words.joined(separator: "  ·  ")
    }
}

func durationText(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds >= 0 && seconds < 1e10 else { return "时长未知" }
    let t = Int(seconds.rounded())
    return t >= 3600 ? String(format: "%d:%02d:%02d", t/3600, t/60%60, t%60)
                     : String(format: "%d:%02d", t/60, t%60)
}

extension FileHandle {
    func readExactly(_ length: Int) throws -> Data {
        var bytes = Data()
        while bytes.count < length {
            guard let chunk = try read(upToCount: length - bytes.count), !chunk.isEmpty else {
                throw ToolError("读取中断，文件可能已损坏或被移动。")
            }
            if bytes.isEmpty { bytes = chunk } else { bytes.append(chunk) }
        }
        return bytes
    }
}

final class EV4Reader: MediaReader {
    let info: EV4Info
    private let input: FileHandle
    private let key: [UInt8]
    private let hash: UInt32

    init(url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        let size = try handle.seekToEnd()
        let footerSize = UInt64(EV4Format.footerSize)
        guard size > footerSize else { throw ToolError("文件太小，缺少 EV4 视频内容。") }
        try handle.seek(toOffset: size - footerSize)
        let meta = try EV4Format.metadata(handle.readExactly(Int(footerSize)))
        guard let version = Int(meta["version"] ?? ""), (1...255).contains(version),
              let type = Int(meta["enctype"] ?? ""), let encoded = meta["passwd"] else {
            throw ToolError("EV4 版本或编码字段无效。")
        }
        guard (1...4).contains(type) else { throw ToolError("暂不支持这种 EV4 编码（类型 \(type)）。") }
        let material = try EV4Format.mediaKey(encoded, version: version)
        key = try EV4Format.normalized(Array(material.utf8), version: version)
        hash = EV4Format.hash(material)

        guard let next = UInt64(meta["next_fp"] ?? "0"), next < size else {
            throw ToolError("EV4 视频长度标记无效。")
        }
        var reserved = max(footerSize, next)
        var imageMeta: [String: String] = [:]
        if next >= footerSize + 512 {
            try handle.seek(toOffset: size - next)
            let encodedImage = try handle.readExactly(512).prefix(while: { $0 != 0 })
            imageMeta = EV4Format.fields(try EV4Format.decodeBlock(encodedImage, type: 3, key: [], hash: 234))
            if let value = imageMeta["fp_img"] {
                guard let start = UInt64(value), start < size, start == 0 || start >= next else {
                    throw ToolError("EV4 封面位置超出文件范围。")
                }
                if start > 0 { reserved = start }
            }
        }
        let seconds = Double(imageMeta["time"] ?? "")
        info = EV4Info(version: version, type: type, mediaBytes: size - reserved,
                       width: Int(imageMeta["video_width"] ?? ""), height: Int(imageMeta["video_height"] ?? ""),
                       seconds: seconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
        input = handle
    }

    deinit { try? input.close() }

    func extract(to url: URL, check: () throws -> Void, progress: (Double) -> Void) throws {
        try input.seek(toOffset: 0)
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw ToolError("无法创建临时视频，请检查输出目录权限和可用空间。") }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        var processed: UInt64 = 0
        var limit = info.mediaBytes
        while processed < limit {
            try check()
            let count = Int(min(info.mediaBytes - processed, UInt64(EV4Format.blockSize)))
            try autoreleasepool {
                let decoded = try EV4Format.decodeBlock(input.readExactly(count), type: info.type, key: key, hash: hash)
                if processed == 0 {
                    limit = Self.trimmedASFSize(firstBlock: decoded, fallback: info.mediaBytes)
                }
                try output.write(contentsOf: decoded.prefix(Int(min(UInt64(count), limit - processed))))
            }
            processed += UInt64(count)
            progress(min(1, Double(processed) / Double(limit)))
        }
        try output.close()
    }

    // Some writers pad the last AES block with random bytes. ASF stores the exact size.
    private static func trimmedASFSize(firstBlock: Data, fallback: UInt64) -> UInt64 {
        let header: [UInt8] = [0x30,0x26,0xb2,0x75,0x8e,0x66,0xcf,0x11,0xa6,0xd9,0,0xaa,0,0x62,0xce,0x6c]
        let properties = Data([0xa1,0xdc,0xab,0x8c,0x47,0xa9,0xcf,0x11,0x8e,0xe4,0,0xc0,0x0c,0x20,0x53,0x65])
        guard firstBlock.starts(with: header), let pos = firstBlock.range(of: properties)?.lowerBound,
              pos + 48 <= firstBlock.count else { return fallback }
        let n = firstBlock[(pos + 40)..<(pos + 48)].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return n > 0 && n <= fallback && fallback - n <= 16 ? n : fallback
    }
}
