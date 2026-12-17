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
    @Published var output: URL?
    @Published var ev4aParams: URL?
    @Published var keepSources = true
    @Published var movingSources = false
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
    var hasPendingEV4A: Bool { items.contains { $0.job.isEV4A && $0.result == nil } }
    var active: QueueItem? { items.first { $0.processing } }

    func pick() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "选择 EV4、EV4A 文件或文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = InputFormat.allCases.compactMap { UTType(filenameExtension: $0.rawValue) } + [.folder]
        panel.prompt = "添加"
        panel.begin { [weak self] response in
            if response == .OK { self?.add(panel.urls) }
        }
    }

    func pickEV4AParams() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "选择 EV4A 授权转换参数"
        panel.message = "请选择与课程匹配的参数 JSON 文件。播放激活码无法直接用于转换。"
        panel.allowedContentTypes = [.json]
        panel.begin { [weak self] response in
            if response == .OK { self?.ev4aParams = panel.url }
        }
    }

    func pickFolder() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "选择输出目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = output ?? items.first?.job.source.deletingLastPathComponent()
        panel.prompt = "选择"
        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url { self?.output = url }
        }
    }

    func showFolder() {
        let lastResult = items.last { $0.result != nil }?.result?.url
        guard let folder = output ?? lastResult?.deletingLastPathComponent()
                ?? items.first?.job.source.deletingLastPathComponent() else {
            message = "转换结果默认保存在每个原文件所在的文件夹。"
            return
        }
        if !NSWorkspace.shared.open(folder) { message = "无法在访达中打开输出目录。" }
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
            let scanned = found.jobs.map { job -> QueueItem in
                var item = QueueItem(job: job)
                if job.isEV4A && !token.isStopped {
                    do { item.status = try job.infoSummary() }
                    catch { item.status = error.localizedDescription }
                }
                return item
            }
            DispatchQueue.main.async {
                if !token.isStopped {
                    let ids = Set(self.items.map(\.id))
                    let added = scanned.filter { !ids.contains($0.id) }
                    self.items += added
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
        if !hasPendingEV4A { ev4aParams = nil }
        note = ""
    }

    func clear() {
        guard !busy else { return }
        items.removeAll()
        ev4aParams = nil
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
        let params = ev4aParams
        let trashSources = !keepSources
        let tasks = items.indices.filter { items[$0].result == nil }.map { ($0, items[$0].job) }
        for (index, job) in tasks { items[index] = QueueItem(job: job) }
        note = ""
        running = true
        stopToken = token
        DispatchQueue.global(qos: .userInitiated).async {
            var succeeded = 0, failed = 0, skipped = 0, repaired = 0
            var trash = SourceTrash()
            for (index, job) in tasks {
                if token.isStopped { break }
                DispatchQueue.main.async {
                    self.items[index].processing = true
                    self.items[index].status = "正在读取文件"
                }
                do {
                    let result = try Converter.convert(job, output: target, mode: format, stop: token,
                                                       ev4aParams: params) { update in
                        DispatchQueue.main.async {
                            self.items[index].fraction = update.fraction
                            self.items[index].status = update.text
                        }
                    }
                    if trashSources { trash.enqueue(job, result: result, index: index) }
                    if result.action == .skipped { skipped += 1 }
                    if result.action == .repaired { repaired += 1 }
                    succeeded += 1
                    DispatchQueue.main.async {
                        self.items[index].processing = false
                        self.items[index].fraction = 1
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
            if trashSources && succeeded > 0 && !token.isStopped {
                DispatchQueue.main.async { self.movingSources = true }
            }
            let cleanup = trash.finish(stop: token) { index, _, error in
                DispatchQueue.main.async {
                    if let error {
                        self.items[index].failure = "结果已保存，原文件未移到废纸篓。\n" + error
                        self.items[index].status = "已保存，原文件未移到废纸篓"
                    } else {
                        self.items[index].status = "原文件已移到废纸篓  ·  " + self.items[index].status
                    }
                }
            }
            let finalNote = (token.isStopped ? "已停止  ·  " : "") + "新转换 \(succeeded - skipped - repaired)"
                + (repaired == 0 ? "" : "，重转 \(repaired)")
                + (skipped == 0 ? "" : "，跳过 \(skipped)")
                + (failed == 0 ? "" : "，失败 \(failed)")
                + (trashSources ? "，移到废纸篓 \(cleanup.moved)" : "")
                + (cleanup.failed == 0 ? "" : "，移动失败 \(cleanup.failed)")
            DispatchQueue.main.async {
                self.keepSources = true
                if !self.hasPendingEV4A { self.ev4aParams = nil }
                self.movingSources = false
                self.note = finalNote
                self.endWork()
            }
        }
    }
}
