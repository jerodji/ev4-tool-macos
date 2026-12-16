import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct QueueItem: Identifiable {
    let job: Job
    var id: String { job.id }
    var status = "等待转换"
    var fraction = 0.0
    var result: Completed?
    var failure: String?
    var processing = false
}

@MainActor
final class QueueModel: ObservableObject {
    @Published var items: [QueueItem] = []
    @Published var mode = OutputMode.mp4
    @Published var output = Paths.output
    @Published var message: String?
    @Published var scanning = false
    @Published var running = false
    @Published var cancelling = false
    @Published var note = ""
    private var stopToken: StopToken?
    var onIdle: (() -> Void)?

    var busy: Bool { scanning || running }
    var finished: Int { items.filter { $0.result != nil }.count }
    var pending: Int { items.count - finished }
    var active: QueueItem? { items.first { $0.processing } }

    func pick() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "选择 EV4 文件或文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "ev4") ?? .data, .folder]
        panel.prompt = "添加"
        panel.begin { [weak self] response in
            if response == .OK { self?.add(panel.urls) }
        }
    }

    func pickFolder() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "选择输出目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = output
        panel.prompt = "选择"
        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url { self?.output = url }
        }
    }

    func showFolder() {
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            if !NSWorkspace.shared.open(output) { message = "无法在访达中打开输出目录。" }
        } catch { message = error.localizedDescription }
    }

    func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard !busy else { message = "请等本次任务结束后再添加文件。"; return }
        scanning = true
        note = ""
        let token = StopToken()
        stopToken = token
        DispatchQueue.global(qos: .userInitiated).async {
            let found = ScanResult.scan(urls, stop: token)
            DispatchQueue.main.async {
                if !token.isStopped {
                    let ids = Set(self.items.map(\.id))
                    let added = found.jobs.filter { !ids.contains($0.id) }
                    self.items += added.map { QueueItem(job: $0) }
                    if !found.errors.isEmpty {
                        let extra = found.errors.count > 4 ? "\n另有 \(found.errors.count - 4) 个路径无法添加。" : ""
                        self.message = found.errors.prefix(4).joined(separator: "\n") + extra
                    } else if added.isEmpty {
                        self.note = "所选文件已在列表中"
                    }
                }
                self.endWork()
            }
        }
    }

    func remove(_ id: String) {
        guard !busy else { return }
        items.removeAll { $0.id == id }
        note = ""
    }

    func clear() {
        guard !busy else { return }
        items.removeAll()
        note = ""
    }

    func stop() {
        guard busy else { return }
        cancelling = true
        stopToken?.stop()
    }

    private func endWork() {
        scanning = false
        running = false
        cancelling = false
        stopToken = nil
        let callback = onIdle
        onIdle = nil
        callback?()
    }

    func start() {
        guard !busy, pending > 0 else { return }
        let token = StopToken(), target = output, format = mode
        let tasks = items.indices.filter { items[$0].result == nil }.map { ($0, items[$0].job) }
        for (index, job) in tasks { items[index] = QueueItem(job: job) }
        note = ""
        running = true
        stopToken = token
        DispatchQueue.global(qos: .userInitiated).async {
            var succeeded = 0, failed = 0
            for (index, job) in tasks {
                if token.isStopped { break }
                DispatchQueue.main.async {
                    self.items[index].processing = true
                    self.items[index].status = "正在读取文件"
                }
                do {
                    let result = try Converter.convert(job, output: target, mode: format, stop: token) { update in
                        DispatchQueue.main.async {
                            self.items[index].fraction = update.fraction
                            self.items[index].status = update.text
                        }
                    }
                    succeeded += 1
                    DispatchQueue.main.async {
                        self.items[index].processing = false
                        self.items[index].result = result
                        self.items[index].status = result.summary
                    }
                } catch is CancellationError {
                    DispatchQueue.main.async {
                        self.items[index].processing = false
                        self.items[index].status = "已停止"
                        self.items[index].fraction = 0
                    }
                    break
                } catch {
                    failed += 1
                    let message = error.localizedDescription
                    DispatchQueue.main.async {
                        self.items[index].processing = false
                        self.items[index].fraction = 0
                        self.items[index].failure = message
                        self.items[index].status = message.components(separatedBy: "\n").first ?? "转换失败"
                    }
                }
            }
            let finalNote = (token.isStopped ? "已停止  ·  " : "") + "本次完成 \(succeeded) 个"
                + (failed == 0 ? "" : "，失败 \(failed) 个")
            DispatchQueue.main.async {
                self.note = finalNote
                self.endWork()
            }
        }
    }
}
