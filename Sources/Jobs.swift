import Foundation
import Darwin

protocol MediaReader {
    func extract(to url: URL, check: () throws -> Void, progress: (Double) -> Void) throws
}

enum InputFormat: String, CaseIterable {
    case ev4, ev4a

    init?(_ url: URL) { self.init(rawValue: url.pathExtension.lowercased()) }
}

enum OutputMode: String, CaseIterable {
    case mp4 = "兼容 MP4"
    case original = "保留原格式"
}

enum Paths {
    static func helper(_ name: String) throws -> URL {
        #if EV4_STANDALONE_CLI
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for directory in path.split(separator: ":") where directory.hasPrefix("/") {
            let candidate = URL(fileURLWithPath: String(directory), isDirectory: true).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        throw ToolError("在 PATH 中找不到 \(name)，请安装 Homebrew 版 FFmpeg 并检查终端的 PATH。")
        #else
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/" + name)
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw ToolError("应用内缺少 \(name)，请使用完整的应用包。")
        }
        return url
        #endif
    }
}

// Both accessors serialize the flag with the same lock.
final class StopToken: @unchecked Sendable {
    private let lock = NSLock()
    private var requested = false
    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return requested
    }
    func stop() {
        lock.lock()
        requested = true
        lock.unlock()
    }
    func check() throws { if isStopped { throw CancellationError() } }
}

// A batch can run for hours. Never trash a new or edited file at a queued path.
struct FileVersion: Equatable, Codable {
    private let device: dev_t
    private let inode: ino_t
    let size: off_t
    private let modified: time_t
    private let nanoseconds: Int

    init?(_ url: URL) {
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0,
              metadata.st_mode & S_IFMT == S_IFREG else { return nil }
        device = metadata.st_dev
        inode = metadata.st_ino
        size = metadata.st_size
        modified = metadata.st_mtimespec.tv_sec
        nanoseconds = metadata.st_mtimespec.tv_nsec
    }
}

struct Job: Identifiable, Equatable {
    let source: URL
    let subfolders: [String]
    let sourceVersion: FileVersion?
    var id: String { source.path }
    var isEV4A: Bool { InputFormat(source) == .ev4a }
    func infoSummary() throws -> String {
        if isEV4A { return try EV4AInfo.read(source).summary }
        return try EV4Reader(url: source).info.summary
    }
    var displayName: String { (subfolders + [source.lastPathComponent]).joined(separator: "/") }
    func directory(in output: URL) -> URL {
        subfolders.reduce(output) { $0.appendingPathComponent($1, isDirectory: true) }
    }
}

struct ScanResult {
    var jobs: [Job] = []
    var errors: [String] = []
    static func scan(_ urls: [URL], stop: StopToken) -> ScanResult {
        let fm = FileManager.default
        var result = ScanResult()
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        func include(_ url: URL, folders: [String]) {
            if seen.insert(url.path).inserted {
                result.jobs.append(Job(source: url, subfolders: folders, sourceVersion: FileVersion(url)))
            }
        }
        for supplied in urls {
            if stop.isStopped { break }
            do {
                guard supplied.isFileURL else { throw ToolError("只支持本机文件或文件夹。") }
                guard try supplied.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
                else { throw ToolError("请直接选择源文件或文件夹，跳过符号链接。") }
                let root = supplied.standardizedFileURL.resolvingSymlinksInPath()
                let props = try root.resourceValues(forKeys: Set(keys))
                if props.isDirectory == true {
                    let prefix = root.pathComponents.count
                    let label = root.lastPathComponent == "/" ? [] : [root.lastPathComponent]
                    guard let walk = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                        options: [.skipsPackageDescendants],
                        errorHandler: { url, error in
                            result.errors.append("\(url.lastPathComponent) · \(error.localizedDescription)")
                            return true
                        }) else { throw ToolError("无法读取文件夹。") }
                    var found: [URL] = []
                    for case let file as URL in walk {
                        if stop.isStopped { break }
                        let name = file.lastPathComponent
                        if name == ".Trash" || name == ".Trashes" {
                            walk.skipDescendants()
                            continue
                        }
                        guard !name.hasPrefix("._"), InputFormat(file) != nil else { continue }
                        do {
                            let items = try file.resourceValues(forKeys: Set(keys))
                            if items.isRegularFile == true && items.isSymbolicLink != true { found.append(file) }
                        } catch { result.errors.append("\(file.lastPathComponent) · \(error.localizedDescription)") }
                    }
                    if found.isEmpty && !stop.isStopped { throw ToolError("文件夹及其子目录中没有找到 .ev4 或 .ev4a 文件。") }
                    for url in found.sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) {
                        let tail = Array(url.deletingLastPathComponent().pathComponents.dropFirst(prefix))
                        include(url, folders: label + tail)
                    }
                } else if props.isRegularFile == true && InputFormat(root) != nil {
                    include(root, folders: [])
                } else {
                    throw ToolError("请选择 .ev4、.ev4a 文件或包含它们的文件夹。")
                }
            } catch { result.errors.append("\(supplied.lastPathComponent) · \(error.localizedDescription)") }
        }
        return result
    }
}

struct Update {
    let fraction: Double
    let text: String
    init(_ fraction: Double, _ text: String) {
        self.fraction = min(1, max(0, fraction))
        self.text = text
    }
}

struct Completed {
    enum Action { case converted, repaired, skipped }
    let url: URL
    let summary: String
    let savedVersion: FileVersion?
    var action: Action = .converted
}

/// Only enqueue successful conversions. Never rescan a directory to decide what to move.
struct SourceTrash {
    private var entries: [(index: Int, job: Job, result: Completed)] = []

    mutating func enqueue(_ job: Job, result: Completed, index: Int) {
        entries.append((index, job, result))
    }

    func finish(stop: StopToken, report: (Int, URL, String?) -> Void) -> (moved: Int, failed: Int) {
        var moved = 0, failed = 0
        for (index, job, result) in entries {
            if stop.isStopped { break }
            do {
                guard let saved = result.savedVersion, FileVersion(result.url) == saved else {
                    throw ToolError("输出文件已变化或无法访问，已跳过原文件。")
                }
                guard let source = job.sourceVersion, FileVersion(job.source) == source else {
                    throw ToolError("原文件已变化或无法访问，已跳过。")
                }
                try stop.check()
                try FileManager.default.trashItem(at: job.source, resultingItemURL: nil)
                moved += 1
                report(index, job.source, nil)
            } catch is CancellationError {
                break
            } catch {
                failed += 1
                report(index, job.source, error.localizedDescription)
            }
        }
        return (moved, failed)
    }
}

/// Use a fresh, private staging directory on the destination volume. A rename
/// with RENAME_EXCL creates new files. Only confirmed failed MP4s can be replaced.
enum Converter {
    static func convert(_ job: Job, output: URL?, mode: OutputMode, stop: StopToken, ev4aParams: URL? = nil,
                        notify: (Update) -> Void) throws -> Completed {
        try stop.check()
        let fm = FileManager.default
        guard let source = job.sourceVersion, FileVersion(job.source) == source else {
            throw ToolError("原文件已变化或无法访问，请重新添加。")
        }
        let reader: any MediaReader
        if job.isEV4A {
            reader = try EV4AReader(url: job.source, parameters: ev4aParams)
        } else {
            reader = try EV4Reader(url: job.source)
        }
        let base = job.source.deletingPathExtension().lastPathComponent
        let dir: URL
        if let output {
            dir = job.directory(in: output)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let realDir = dir.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            guard realDir.starts(with: output.resolvingSymlinksInPath().standardizedFileURL.pathComponents)
            else { throw ToolError("输出子目录包含指向外部的符号链接，已跳过。") }
        } else {
            dir = job.source.deletingLastPathComponent()
        }
        var candidates = mode == .mp4 ? try ExistingOutput.candidates(in: dir, base: base, ext: "mp4", stop: stop) : []
        if let match = candidates.first(where: { $0.isVerified(for: job) }) {
            return try match.skipped(job)
        }
        guard fm.isWritableFile(atPath: dir.path) else {
            throw ToolError("保存目录不可写，请更改保存位置或用 -o 指定可写目录。")
        }
        let temp = dir.appendingPathComponent(".ev4-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var keepStaging = false
        defer { if !keepStaging { try? fm.removeItem(at: temp) } }
        let raw = temp.appendingPathComponent("source.media")
        let movie = temp.appendingPathComponent("converted.mp4")
        let media = MediaTool(temp: temp, stop: stop)
        var last = -1.0
        let weight = mode == .mp4 ? 0.14 : 0.94
        try reader.extract(to: raw, check: stop.check) { ratio in
            if ratio - last >= 0.01 || ratio == 1 {
                notify(Update(weight * ratio, "正在解码"))
                last = ratio
            }
        }
        notify(Update(weight, "检查音视频"))
        let original = try media.probe(raw)
        if mode == .original {
            candidates = try ExistingOutput.candidates(in: dir, base: base, ext: original.fileExtension, stop: stop)
        }
        // With an external key, the first block alone cannot establish that all
        // subsequent blocks decode. Validate before accepting an older namesake.
        let checkedSource = job.isEV4A && !candidates.isEmpty
        if checkedSource { try media.verifyPlayback(raw) }
        var repair: ExistingOutput?
        for candidate in candidates {
            try stop.check()
            notify(Update(weight, "核对已有结果"))
            switch try candidate.inspect(raw: raw, original: original, mode: mode, media: media) {
            case .complete:
                if mode == .mp4 { candidate.remember(job) }
                return try candidate.skipped(job)
            case .broken:
                if repair == nil { repair = candidate }
            case .unrelated: continue
            }
        }
        let file: URL, ext: String, finalMedia: MediaDetails
        if mode == .original || original.isNativeMP4 {
            file = raw
            ext = original.fileExtension
            finalMedia = original
        } else {
            try media.export(raw, to: movie, details: original) { ratio, text in
                notify(Update(weight + ratio * (0.98 - weight), text))
            }
            notify(Update(0.98, "校验 MP4"))
            let result = try media.probe(movie)
            try result.validate(against: original)
            file = movie
            ext = "mp4"
            finalMedia = result
        }
        notify(Update(0.99, "检查完整音视频"))
        if file != raw || !checkedSource { try media.verifyPlayback(file) }
        try stop.check()
        guard let savedVersion = FileVersion(file), FileVersion(job.source) == source else {
            throw ToolError("转换期间文件发生变化，未保存结果。")
        }
        if mode == .mp4 {
            ExistingOutput(url: file, version: savedVersion).remember(job)
        }
        if let repair {
            // Swap only after the replacement is complete. The failed copy then lives
            // in our private staging directory and is removed by normal cleanup.
            guard FileVersion(repair.url) == repair.version else {
                throw ToolError("待替换的 MP4 已变化，未覆盖，请重试。")
            }
            guard renamex_np(file.path, repair.url.path, UInt32(RENAME_SWAP)) == 0 else {
                throw ToolError("替换损坏的 MP4 失败，\(String(cString: strerror(errno)))。")
            }
            // A concurrent writer may have replaced the old file between lstat and swap.
            guard FileVersion(file) == repair.version else {
                if FileVersion(repair.url) == savedVersion,
                   renamex_np(file.path, repair.url.path, UInt32(RENAME_SWAP)) == 0 {
                    throw ToolError("MP4 在替换时发生变化，已恢复。")
                }
                keepStaging = true
                throw ToolError("MP4 在替换时发生变化，已保留临时文件，请检查 \(temp.path)。")
            }
            notify(Update(1, "已重新转换"))
            return Completed(url: repair.url, summary: "已重新转换  ·  " + finalMedia.summary,
                             savedVersion: savedVersion, action: .repaired)
        }
        for i in 1...10000 {
            let suffix = i == 1 ? "" : " (\(i))"
            let url = dir.appendingPathComponent(base + suffix + "." + ext)
            if renamex_np(file.path, url.path, UInt32(RENAME_EXCL)) == 0 {
                notify(Update(1, "已完成"))
                return Completed(url: url, summary: finalMedia.summary, savedVersion: savedVersion)
            }
            let code = errno
            guard code == EEXIST else { throw ToolError("保存失败，\(String(cString: strerror(code)))。") }
        }
        throw ToolError("同名文件过多，请更换输出目录。")
    }
}
