import Foundation
import Darwin

enum Command {
    #if EV4_STANDALONE_CLI
    private static let invocation = CommandLine.arguments[0]
    #else
    private static let invocation = "./decrypt"
    #endif

    static let usage = """
    EV4 转换器 · macOS

    \(invocation) [选项] 路径 [更多路径 …]

    可直接将 .ev4 文件或文件夹拖进终端，文件夹会递归扫描。
    默认保留 EV4。已验证的完整 MP4 自动跳过，损坏的 MP4 重新转换后替换。
    同名但内容不同的视频会保留，新结果自动加编号。

      -o, --output 目录       指定保存目录，默认与每个 EV4 源文件同目录
          --trash             仅将已成功转换或已核实跳过的 EV4 移到废纸篓
          --original          保留原始容器及编码，如 WMV
          --info, --viewMeta  仅读取版本、类型、尺寸、时长和大小
      -h, --help              查看帮助
          --                  后续参数均作为路径处理

    示例
      \(invocation) "/路径/第一讲.ev4"
      \(invocation) "/路径/课程文件夹"
      \(invocation) --trash "/路径/课程文件夹"
      \(invocation) --original -o "./原格式" "/路径/第一讲.ev4"

    请仅处理你有权转换的本地文件。
    """
    static func run(_ args: [String]) -> Int32 {
        var mode = OutputMode.mp4
        var infoOnly = false, pathsOnly = false
        var trashSources = false
        var output: URL?
        var inputs = [URL]()
        let interactive = isatty(STDERR_FILENO) != 0
        var it = args.makeIterator()
        func err(_ message: String) { FileHandle.standardError.write(Data(message.utf8)) }
        while let arg = it.next() {
            if !pathsOnly {
                switch arg {
                case "-h", "--help": print(usage); return 0
                case "--info", "--viewMeta": infoOnly = true; continue
                case "--trash": trashSources = true; continue
                case "--original": mode = .original; continue
                case "-o", "--output":
                    guard let name = it.next(), !name.isEmpty else { err("请在 \(arg) 后提供输出目录。\n"); return 2 }
                    output = URL(fileURLWithPath: (name as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
                    continue
                case "--": pathsOnly = true; continue
                default:
                    if arg.hasPrefix("-") { err("无法识别选项 \(arg)，用 --help 查看用法。\n"); return 2 }
                }
            }
            inputs.append(URL(fileURLWithPath: (arg as NSString).expandingTildeInPath))
        }
        guard !inputs.isEmpty else { print(usage); return 2 }
        if infoOnly && trashSources {
            err("--info 只读取信息，不能与 --trash 一起使用。\n")
            return 2
        }
        let stop = StopToken()
        let events = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
            source.setEventHandler { stop.stop() }
            source.resume()
            return source
        }
        defer { events.forEach { $0.cancel() } }
        let scan = ScanResult.scan(inputs, stop: stop)
        for warning in scan.errors { err("跳过  \(warning)\n") }
        var trash = SourceTrash()
        var count = 0, skipped = 0, repaired = 0
        var errors = scan.errors.count
        for (index, job) in scan.jobs.enumerated() {
            if stop.isStopped { break }
            print("[\(index + 1)/\(scan.jobs.count)] \(job.displayName)")
            fflush(stdout)
            do {
                if infoOnly {
                    print("  \(try EV4Reader(url: job.source).info.summary)")
                } else {
                    var last = -1
                    let value = try Converter.convert(job, output: output, mode: mode, stop: stop) { update in
                        let percent = Int(update.fraction * 100)
                        if interactive && percent != last {
                            err("\r  \(String(format: "%3d", percent))%  \(update.text)                ")
                            last = percent
                        }
                    }
                    if interactive { err("\r\u{1B}[2K") }
                    if value.action == .skipped { skipped += 1 }
                    if value.action == .repaired { repaired += 1 }
                    if trashSources { trash.enqueue(job, result: value, index: index) }
                    print("  \(value.summary)\n  → \(value.url.path)")
                }
                count += 1
            } catch is CancellationError { break }
            catch {
                if interactive { err("\r\u{1B}[2K") }
                err("  失败  \(job.source.lastPathComponent)  \(error.localizedDescription)\n")
                errors += 1
            }
        }
        let cleanup = trash.finish(stop: stop) { _, source, error in
            if let error { err("  未移到废纸篓  \(source.path)  \(error)\n") }
        }
        if trashSources {
            print("已移到废纸篓 \(cleanup.moved) 个 EV4 原文件，移动失败 \(cleanup.failed) 个。")
        }
        if stop.isStopped { err("\n已停止，完成 \(count) 个文件。\n"); return 130 }
        if infoOnly {
            print("读取 \(count) 个，失败 \(errors) 个。")
        } else {
            print("新转换 \(count - skipped - repaired) 个，重新转换 \(repaired) 个，已跳过 \(skipped) 个，失败 \(errors) 个。")
        }
        return (errors == 0 && cleanup.failed == 0 && count > 0) ? 0 : 1
    }
}
