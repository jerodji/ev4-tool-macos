import Foundation
import CryptoKit

// Layout observed in EV4A files with a JSON record followed by a 256-byte trailer.
// Read only the bounded record, never the encrypted media or an embedded image for --info.
struct EV4AInfo {
    let mode: UInt32
    let payloadSize: UInt64
    let course: String?

    private struct Record: Decodable {
        let type: String
        let course_name: String?
    }

    static func read(_ url: URL) throws -> Self {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try read(handle)
    }

    static func read(_ handle: FileHandle) throws -> Self {
        let size = try handle.seekToEnd()
        let trailerSize: UInt64 = 256
        let invalid = ToolError("无法识别 EV4A 尾部信息，请确认文件完整且格式受支持。")
        guard size > trailerSize else { throw invalid }
        try handle.seek(toOffset: size - trailerSize)
        let trailer = try handle.readExactly(Int(trailerSize))
        func littleEndian32(_ offset: Int) -> UInt32 {
            trailer[offset..<(offset + 4)].reversed().reduce(0) { ($0 << 8) | UInt32($1) }
        }
        let length = UInt64(littleEndian32(200))
        guard length > 0, length <= 65536, length < size - trailerSize else { throw invalid }
        let payload = size - trailerSize - length
        guard payload >= 16 else { throw invalid }
        try handle.seek(toOffset: payload)
        let data = try handle.readExactly(Int(length))
        guard let record = try? JSONDecoder().decode(Record.self, from: data),
              record.type == "ev4a" else { throw invalid }
        // Keep untrusted course titles on one line in both the terminal and the queue.
        let excluded = CharacterSet.controlCharacters.union(.newlines)
        let course = record.course_name.map {
            String($0.unicodeScalars.filter { !excluded.contains($0) }
                .prefix(80)).trimmingCharacters(in: .whitespaces)
        }
        return Self(mode: littleEndian32(150), payloadSize: payload, course: course)
    }

    var summary: String {
        var parts = ["EV4A", "模式 \(mode)"]
        if let course, !course.isEmpty { parts.append(course) }
        parts.append(ByteCountFormatter.string(fromByteCount: Int64(payloadSize), countStyle: .file))
        parts.append(mode == 110 ? "转换需授权参数" : "暂不支持转换")
        return parts.joined(separator: "  ·  ")
    }
}

// Mode 110 interoperability based on wjtianze/evplayer-unlocker (MIT).
// See Resources/EV4A-LICENSE.txt. Only explicitly supplied local parameters are used.
private struct EV4AParameters {
    private let master: Data
    private let operations: [UInt8]

    init(url: URL) throws {
        struct Fields: Decodable {
            let master: String
            let operations: String
        }
        guard let version = FileVersion(url), (1...4096).contains(version.size),
              let file = try? FileHandle(forReadingFrom: url) else {
            throw ToolError("请提供可读取的 EV4A 参数 JSON 文件（最大 4 KB）。")
        }
        defer { try? file.close() }
        guard let bytes = try? file.readExactly(Int(version.size)), FileVersion(url) == version,
              let fields = try? JSONDecoder().decode(Fields.self, from: bytes),
              fields.master.utf8.count == 64, let master = try? Data(hexString: fields.master),
              (1...32).contains(fields.operations.utf8.count),
              fields.operations.utf8.allSatisfy({ "+-*/".utf8.contains($0) }) else {
            throw ToolError("EV4A 参数格式无效，请检查 JSON 中的 master 和 operations。")
        }
        self.master = master
        operations = Array(fields.operations.utf8)
    }

    // Signed bytes, wrapping 32-bit arithmetic and lowercase ASCII hex are part of
    // the file format. MD5 here is required by this legacy format, not for integrity.
    func key(for index: Int32) -> [UInt8] {
        var value = master.reduce(Int32(0)) { $0 + Int32(Int8(bitPattern: $1)) }
        for op in operations {
            switch op {
            case 43: value = value &+ index &+ 1
            case 45: value = value &+ 2 &- index
            case 42: value = value &* index &+ 3
            default: value = value / index &+ 4
            }
        }
        let hex = Array("0123456789abcdef".utf8)
        let digest = Insecure.MD5.hash(data: master + Data("-\(value)".utf8))
        return digest.flatMap { [hex[Int($0 >> 4)], hex[Int($0 & 15)]] }
    }
}

struct EV4AReader: MediaReader {
    private let input: FileHandle
    private let parameters: EV4AParameters
    private let size: UInt64

    init(url: URL, parameters urlForParameters: URL?) throws {
        input = try FileHandle(forReadingFrom: url)
        let info = try EV4AInfo.read(input)
        guard info.mode == 110 else { throw ToolError("暂不支持 EV4A 模式 \(info.mode)，当前仅支持模式 110。") }
        guard let urlForParameters else {
            throw ToolError("EV4A 模式 110 需要授权转换参数。请在 App 选择参数文件或使用 --ev4a-params 指定 JSON 文件。播放激活码无法直接使用。")
        }
        parameters = try EV4AParameters(url: urlForParameters)
        size = info.payloadSize
        guard size % 16 == 0 else { throw ToolError("EV4A 媒体长度异常，文件可能不完整。") }
        // Validate before considering cached output or creating a staging directory.
        try input.seek(toOffset: 0)
        let first = try EV4Format.decryptAES(input.readExactly(16), key: parameters.key(for: 1))
        let length = UInt64(first.unsignedBE32(at: 0))
        guard first[4..<8].elementsEqual("ftyp".utf8), (16...4096).contains(length), length <= size else {
            throw ToolError("EV4A 参数与文件不匹配，或内部媒体不是受支持的 MP4。")
        }
    }

    func extract(to url: URL, check: () throws -> Void, progress: (Double) -> Void) throws {
        try input.seek(toOffset: 0)
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw ToolError("无法创建 EV4A 临时视频。") }
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let blockSize: UInt64 = 256 * 1024
        var offset: UInt64 = 0
        while offset < size {
            try check()
            guard let index = Int32(exactly: offset / blockSize + 1) else { throw ToolError("EV4A 文件过大。") }
            let count = min(blockSize, size - offset)
            try autoreleasepool {
                let data = try input.readExactly(Int(count))
                try file.write(contentsOf: EV4Format.decryptAES(data, key: parameters.key(for: index)))
            }
            offset += count
            progress(Double(offset) / Double(size))
        }
        try validateMP4(file, check: check)
        try file.close()
    }

    // Walk declared box lengths rather than searching for byte strings in media data.
    // The JSON and trailer were already excluded. Only final block padding may remain.
    private func validateMP4(_ file: FileHandle, check: () throws -> Void) throws {
        let invalid = ToolError("EV4A 内部的 MP4 结构不完整或参数不匹配，未保存结果。")
        var offset: UInt64 = 0
        var hasMovie = false, hasData = false
        while offset < size {
            try check()
            let remaining = size - offset
            if remaining < 8 { break }
            try file.seek(toOffset: offset)
            let header = try file.readExactly(8)
            let type = String(decoding: header.suffix(4), as: UTF8.self)
            // A short final free/skip box is part of the movie and must be preserved.
            if remaining <= 16 && !["free", "skip", "wide", "mdat", "moov"].contains(type) { break }
            var length = UInt64(header.unsignedBE32(at: 0))
            var minimum: UInt64 = 8
            if length == 1 {
                guard remaining >= 16 else { throw invalid }
                length = try file.readExactly(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                minimum = 16
            }
            guard length >= minimum, length <= remaining else { throw invalid }
            if type == "moov" { hasMovie = true }
            if type == "mdat" { hasData = true }
            offset += length
        }
        guard hasMovie, hasData, size - offset <= 16 else { throw invalid }
        if offset < size { try file.truncate(atOffset: offset) }
    }
}
