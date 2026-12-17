import Foundation
import Darwin

struct MediaDetails {
    struct Track {
        let codec: String
        let kind: String
        let pix: String
        let tag: String
        let width, height: Int
        let attached: Bool

        init(_ data: [String: Any]) {
            codec = data["codec_name"] as? String ?? ""
            kind = data["codec_type"] as? String ?? ""
            tag = data["codec_tag_string"] as? String ?? ""
            pix = data["pix_fmt"] as? String ?? ""
            width = data["width"] as? Int ?? 0
            height = data["height"] as? Int ?? 0
            attached = (data["disposition"] as? [String: Any])?["attached_pic"] as? Int == 1
        }
    }
    let video: Track?
    let audio: [Track]
    let seconds: Double?
    let fileExtension: String

    init(json: Data) throws {
        guard let data = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let f = data["format"] as? [String: Any], let format = f["format_name"] as? String,
              let streams = data["streams"] as? [[String: Any]] else {
            throw ToolError("无法读取媒体流。请确认 EV4 文件完整。")
        }
        let tracks = streams.map(Track.init)
        video = tracks.first { $0.kind == "video" && !$0.attached && $0.width > 0 && $0.height > 0 }
        audio = tracks.filter { $0.kind == "audio" }
        guard video != nil || !audio.isEmpty else { throw InvalidMedia(message: "未找到可用的音视频轨道。") }
        let rawDuration = Double(f["duration"] as? String ?? "")
        seconds = rawDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let brand = (f["tags"] as? [String: Any])?["major_brand"] as? String ?? ""
        switch format.split(separator: ",").first {
        case "mov":
            if brand.hasPrefix("qt") { fileExtension = "mov" }
            else if brand.hasPrefix("3g") { fileExtension = "3gp" }
            else { fileExtension = video == nil ? "m4a" : "mp4" }
        case "asf": fileExtension = video == nil ? "wma" : "wmv"
        case "matroska": fileExtension = "mkv"
        case "mpegts": fileExtension = "ts"
        case "mpeg": fileExtension = "mpg"
        case "avi", "flv", "ogg", "wav", "aac", "mp3", "rm", "h264", "hevc": fileExtension = format
        default: throw ToolError("暂不支持源视频容器 \(format)。")
        }
    }

    var copyVideo: Bool {
        guard let track = video else { return false }
        return track.codec == "h264" && ["yuv420p", "yuvj420p"].contains(track.pix) ||
            track.codec == "hevc" && ["yuv420p", "yuv420p10le"].contains(track.pix)
    }
    var copyAudio: Bool { audio.allSatisfy { $0.codec == "aac" } }
    var isNativeMP4: Bool {
        fileExtension == "mp4" && copyVideo && copyAudio && (video?.codec != "hevc" || video?.tag == "hvc1")
    }
    var summary: String {
        var words = [String]()
        if let v = video { words += ["\(v.width) × \(v.height)", v.codec.uppercased()] }
        if let a = audio.first { words.append(a.codec.uppercased()) }
        if let seconds { words.append(durationText(seconds)) }
        return words.joined(separator: "  ·  ")
    }

    static func durationTolerance(_ seconds: Double) -> Double {
        min(2.0, max(0.2, seconds * 0.01))
    }

    func validate(against input: MediaDetails) throws {
        guard video != nil, isNativeMP4, audio.count == input.audio.count else {
            throw ToolError("MP4 音视频轨道校验失败，未保存不完整的文件。")
        }
        if let a = input.seconds, let b = seconds, abs(a-b) > Self.durationTolerance(a) {
            throw ToolError("转换前后时长不一致，请尝试「保留原格式」。")
        }
    }
}

// Only identified media errors may trigger replacement of an existing file.
// A missing tool, a permission error or cancellation must propagate to the batch.
struct InvalidMedia: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct MediaTool {
    let temp: URL
    let stop: StopToken

    // The application processes only local media, with no playlists or network protocols.
    private var inputOptions: [String] {
        ["-protocol_whitelist", "file", "-format_whitelist",
         "mov,asf,avi,flv,matroska,webm,mpeg,mpegts,h264,hevc,aac,mp3,ogg,wav,rm"]
    }

    func probe(_ source: URL) throws -> MediaDetails {
        let args = ["-v", "error", "-of", "json", "-show_entries",
                    "format=format_name,duration:format_tags=major_brand:stream=codec_type,codec_name,codec_tag_string,width,height,pix_fmt:stream_disposition=attached_pic"]
            + inputOptions + ["-i", source.path]
        return try MediaDetails(json: run("ffprobe", args: args))
    }

    // ffprobe can still report a valid duration when the last media packets are missing.
    func verifyPlayback(_ url: URL) throws {
        let args = ["-hide_banner", "-nostdin", "-v", "error", "-xerror",
                    "-abort_on", "empty_output_stream"] + inputOptions
            + ["-i", url.path, "-map", "0:V:0?", "-map", "0:a?", "-f", "null", "-"]
        _ = try run("ffmpeg", args: args)
    }

    // Older releases didn't record the source. Compare small decoded frames, allowing
    // for lossy H.264 encoding. Never infer ownership from duration and size alone.
    func samePictures(_ source: URL, _ candidate: URL, seconds: Double) throws -> Bool {
        func picture(_ file: URL, at time: Double) throws -> Data {
            let frame = temp.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: frame) }
            let args = ["-hide_banner", "-nostdin", "-v", "error", "-xerror", "-n"]
                + inputOptions + ["-ss", String(time), "-i", file.path, "-map", "0:V:0",
                                  "-frames:v", "1", "-vf", "scale=48:28:flags=area,format=gray",
                                  "-f", "rawvideo", frame.path]
            _ = try run("ffmpeg", args: args)
            return try Data(contentsOf: frame)
        }
        for fraction in [0.0, 0.4, 0.8] {
            let time = seconds * fraction
            let a = try picture(source, at: time)
            let b = try picture(candidate, at: time)
            guard a.count == 48 * 28, b.count == a.count else { return false }
            let difference = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            if difference > 5 * a.count { return false }
        }
        return true
    }

    // Two recordings can show the same slides with different narration.
    // Match a short mono excerpt, allowing for a codec's initial audio delay.
    func sameAudio(_ source: URL, _ candidate: URL, track: Int, seconds: Double) throws -> Bool {
        func samples(_ file: URL, start: Double) throws -> [Double] {
            let clip = temp.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: clip) }
            let args = ["-hide_banner", "-nostdin", "-v", "error", "-xerror", "-n"]
                + inputOptions + ["-ss", String(start), "-i", file.path, "-t", "3",
                                  "-map", "0:a:\(track)", "-ac", "1", "-ar", "4000", "-f", "s16le", clip.path]
            _ = try run("ffmpeg", args: args)
            return try Data(contentsOf: clip).withUnsafeBytes { data in
                data.bindMemory(to: Int16.self).map(Double.init)
            }
        }
        for start in seconds > 12 ? [seconds * 0.25, seconds * 0.65] : [0.0] {
            let a = try samples(source, start: start)
            let b = try samples(candidate, start: start)
            let n = min(a.count, b.count)
            guard n >= 200 else { return false }
            let margin = min(800, n / 4)
            var matched = false
            for delay in -margin...margin {
                var aa = 0.0, bb = 0.0, ab = 0.0
                for i in stride(from: margin, to: n - margin, by: 3) {
                    let x = a[i], y = b[i + delay]
                    aa += x * x
                    bb += y * y
                    ab += x * y
                }
                if max(aa, bb) == 0 || ab > 0.8 * sqrt(aa * bb) {
                    matched = true
                    break
                }
            }
            if !matched { return false }
        }
        return true
    }

    func export(_ source: URL, to movie: URL, details: MediaDetails,
                progress: (Double, String) -> Void) throws {
        guard details.video != nil else { throw ToolError("此文件仅包含音频，请选择「保留原格式」。") }
        let label = details.copyVideo ? "正在封装 MP4" : "正在转为 H.264"
        progress(0, label)
        var args = ["-hide_banner", "-nostdin", "-v", "error", "-nostats", "-stats_period", "0.25",
                    "-progress", "pipe:1", "-xerror", "-n"] + inputOptions
        args += ["-i", source.path, "-map", "0:V:0", "-map", "0:a?", "-map_metadata", "-1", "-map_chapters", "-1"]
        if details.copyVideo {
            args += ["-c:v", "copy"]
            if details.video?.codec == "hevc" { args += ["-tag:v", "hvc1"] }
        } else {
            args += ["-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2", "-c:v", "libx264", "-preset", "veryfast",
                     "-crf", "17", "-pix_fmt", "yuv420p"]
        }
        if details.copyAudio {
            args += ["-c:a", "copy"]
        } else {
            // WMA variable packet sizes can cause overlapping timestamps when encoding AAC.
            args += ["-af", "aresample=async=1:first_pts=0", "-c:a", "aac", "-b:a", "160k"]
        }
        args += ["-movflags", "+faststart", "-f", "mp4", movie.path]
        _ = try run("ffmpeg", args: args) { us in
            let elapsed = Double(us) / 1_000_000
            progress(min(1, elapsed / (details.seconds ?? max(1, elapsed + 60))), label)
        }
    }

    // Capture subprocess output inside the job's private folder to keep long conversions
    // independent of pipe buffer limits. The worker polls only while the child is alive.
    private func run(_ tool: String, args: [String], progress: (Int64) -> Void = { _ in }) throws -> Data {
        try stop.check()
        let command = Process()
        command.executableURL = try Paths.helper(tool)
        command.arguments = args
        command.currentDirectoryURL = temp
        command.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C", "TMPDIR": temp.path]
        command.standardInput = FileHandle.nullDevice
        func newFile() throws -> URL {
            let file = temp.appendingPathComponent(UUID().uuidString)
            guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
                throw ToolError("无法创建媒体处理临时文件。")
            }
            return file
        }
        let out = try newFile(), err = try newFile()
        let stdout = try FileHandle(forWritingTo: out)
        let stderr = try FileHandle(forWritingTo: err)
        let capture = try FileHandle(forReadingFrom: out)
        defer { try? stdout.close(); try? stderr.close(); try? capture.close() }
        command.standardOutput = stdout
        command.standardError = stderr
        try command.run()
        var interrupted: TimeInterval?
        var pending = ""
        while command.isRunning {
            if stop.isStopped && command.isRunning {
                if let since = interrupted {
                    if ProcessInfo.processInfo.systemUptime - since > 3 && command.isRunning {
                        _ = Darwin.kill(command.processIdentifier, SIGKILL)
                    }
                } else {
                    interrupted = ProcessInfo.processInfo.systemUptime
                    command.terminate()
                }
            }
            if tool == "ffmpeg", let bytes = try? capture.read(upToCount: 65536), !bytes.isEmpty {
                pending += String(decoding: bytes, as: UTF8.self)
                let lines = pending.components(separatedBy: "\n")
                pending = lines.last ?? ""
                for line in lines.dropLast() where line.hasPrefix("out_time_us=") {
                    if let value = Int64(line.dropFirst(12)), value >= 0 { progress(value) }
                }
            }
            Thread.sleep(forTimeInterval: 0.09)
        }
        command.waitUntilExit()
        try stop.check()
        if command.terminationStatus != 0 {
            let errorFile = try FileHandle(forReadingFrom: err)
            defer { try? errorFile.close() }
            let raw = try errorFile.read(upToCount: 4096) ?? Data()
            let detail = String(decoding: raw, as: UTF8.self)
                .replacingOccurrences(of: temp.path + "/", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = tool == "ffprobe" ? "无法识别解码后的媒体，请检查源文件。" : "生成 MP4 失败，可以尝试「保留原格式」。"
            let message = detail.isEmpty ? reason : reason + "\n" + String(detail.prefix(350))
            let corrupt = ["invalid data found", "moov atom not found", "partial file",
                           "error while decoding", "invalid nal unit", "corrupt input packet",
                           "error submitting packet", "end of file", "empty output stream",
                           "error reading header", "corrupt decoded frame", "invalid atom size"]
            if command.terminationReason == .exit, command.terminationStatus != 0,
               corrupt.contains(where: { detail.lowercased().contains($0) }) {
                throw InvalidMedia(message: message)
            }
            throw ToolError(message)
        }
        if tool == "ffmpeg" { return Data() }
        return try capture.read(upToCount: 1 << 20) ?? Data()
    }
}
