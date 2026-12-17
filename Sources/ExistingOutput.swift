import Foundation
import Darwin

// Store only file identities, sizes and modification times. Copies, edited files,
// older releases and volumes without xattrs all fall back to checking the media.
private struct MP4Record: Codable, Equatable {
    let source: FileVersion
    let output: FileVersion
    static let key = "local.ev4tool.macos.verified-mp4-v1"

    static func read(_ url: URL) -> MP4Record? {
        var data = Data(count: 1024)
        let length = data.withUnsafeMutableBytes { bytes in
            getxattr(url.path, key, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
        }
        guard length > 0 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data.prefix(length))
    }

    func write(_ url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        _ = data.withUnsafeBytes { bytes in
            setxattr(url.path, Self.key, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
        }
    }
}

struct ExistingOutput {
    let url: URL
    let version: FileVersion

    enum Status { case complete, broken, unrelated }

    // Older releases used numbered names for collisions. Look for a matching
    // conversion there too, without following links or opening special files.
    static func candidates(in dir: URL, base: String, ext: String, stop: StopToken) throws -> [Self] {
        var found: [Self] = []
        for i in 1...10000 {
            try stop.check()
            let suffix = i == 1 ? "" : " (\(i))"
            let url = dir.appendingPathComponent(base + suffix + "." + ext)
            if let version = FileVersion(url) {
                found.append(Self(url: url, version: version))
            } else if !FileManager.default.fileExists(atPath: url.path) {
                break
            }
        }
        return found
    }

    func isVerified(for job: Job) -> Bool {
        guard let source = job.sourceVersion else { return false }
        return MP4Record.read(url) == MP4Record(source: source, output: version)
    }

    func remember(_ job: Job) {
        guard let source = job.sourceVersion, FileVersion(job.source) == source,
              FileVersion(url) == version else { return }
        MP4Record(source: source, output: version).write(url)
    }

    func skipped(_ job: Job) throws -> Completed {
        guard FileVersion(job.source) == job.sourceVersion, FileVersion(url) == version else {
            throw ToolError("核对时文件发生变化，请重试。")
        }
        return Completed(url: url, summary: "已跳过，已有完整结果", savedVersion: version, action: .skipped)
    }

    func inspect(raw: URL, original: MediaDetails, mode: OutputMode, media: MediaTool) throws -> Status {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw ToolError("无法读取已有结果，已保留原文件。")
        }
        let mp4 = url.pathExtension.lowercased() == "mp4"
        if version.size == 0 { return mp4 ? .broken : .unrelated }
        let existing: MediaDetails
        do {
            existing = try media.probe(url)
            guard existing.fileExtension == url.pathExtension else { return .unrelated }
            try media.verifyPlayback(url)
        } catch is InvalidMedia {
            return mp4 ? .broken : .unrelated
        }

        if mode == .original || original.isNativeMP4 {
            // A compatible MP4 is extracted byte for byte, including any padding.
            let input = try FileHandle(forReadingFrom: raw)
            defer { try? input.close() }
            let output = try FileHandle(forReadingFrom: url)
            defer { try? output.close() }
            while true {
                try media.stop.check()
                let a = try input.read(upToCount: 1 << 20)
                let b = try output.read(upToCount: 1 << 20)
                if a == nil && b == nil { return .complete }
                if a != b {
                    if let a, a.starts(with: b ?? Data()), try output.read(upToCount: 1) == nil {
                        return mp4 ? .broken : .unrelated
                    }
                    break
                }
            }
        }
        if mode == .original { return .unrelated }
        guard let from = original.video, let to = existing.video,
              to.width == from.width + from.width % 2, to.height == from.height + from.height % 2,
              let inputTime = original.seconds, let outputTime = existing.seconds,
              try media.samePictures(raw, url, seconds: min(inputTime, outputTime)) else {
            return .unrelated
        }
        for index in 0..<min(original.audio.count, existing.audio.count) {
            guard try media.sameAudio(raw, url, track: index, seconds: min(inputTime, outputTime))
            else { return .unrelated }
        }
        let tolerance = MediaDetails.durationTolerance(inputTime)
        if outputTime + tolerance < inputTime || existing.audio.count < original.audio.count {
            return .broken
        }
        guard existing.isNativeMP4, existing.audio.count == original.audio.count,
              abs(inputTime - outputTime) <= tolerance else { return .unrelated }
        return .complete
    }
}
