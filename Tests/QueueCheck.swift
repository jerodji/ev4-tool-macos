import Foundation
import SwiftUI
import AppKit

@main
struct QueueCheck {
    @MainActor static func wait(_ model: QueueModel) async throws {
        while model.busy { try await Task.sleep(nanoseconds: 30_000_000) }
    }

    @MainActor static func layout(_ model: QueueModel, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["EV4_TEST_RENDER"] else { return }
        // Render only this test's in-memory SwiftUI scene. No windows or screen access.
        let view = ConverterView(model: model).frame(width: 750, height: 580)
            .environment(\.colorScheme, .light)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 750, height: 580)
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.layoutSubtreeIfNeeded()
        let bounds = hosting.bounds
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw ToolError("无法绘制测试页面")
        }
        hosting.cacheDisplay(in: bounds, to: rep)
        let png = rep.representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor static func main() async throws {
        let arguments = CommandLine.arguments
        let model = QueueModel()
        precondition(model.output == nil && model.keepSources)
        if arguments[1] == "--ev4a-test" {
            let file = URL(fileURLWithPath: arguments[2])
            model.add([file, file])
            try await wait(model)
            precondition(model.pending == 1 && model.hasPendingEV4A)
            precondition(model.items[0].status.contains("模式 110"))
            try layout(model, name: "EV4A")
            model.output = URL(fileURLWithPath: arguments[4], isDirectory: true)
            model.keepSources = false
            model.start()
            try await wait(model)
            precondition(model.finished == 0 && model.keepSources && model.items[0].failure != nil)
            precondition(FileManager.default.fileExists(atPath: file.path))
            precondition(!FileManager.default.fileExists(atPath: arguments[4]))
            model.ev4aParams = URL(fileURLWithPath: arguments[3])
            try layout(model, name: "EV4ARetry")
            model.start()
            try await wait(model)
            precondition(model.finished == 1 && !model.hasPendingEV4A && model.ev4aParams == nil)
            precondition(model.items[0].result?.action == .converted)
            print("通过  界面 EV4A 信息、缺参数保留源文件、选择参数后重试")
            return
        }
        if arguments[1] == "--trash-test" {
            model.add([URL(fileURLWithPath: arguments[2], isDirectory: true)])
            try await wait(model)
            precondition(model.pending == 3 && model.hasPendingEV4A)
            model.ev4aParams = URL(fileURLWithPath: arguments[3])
            model.keepSources = false
            try layout(model, name: "Trash")
            model.start()
            try await wait(model)
            precondition(model.finished == 2 && model.pending == 1 && model.keepSources)
            precondition(model.items.filter { $0.status.contains("已移到废纸篓") }.count == 2)
            precondition(model.items.filter { $0.result?.action == .skipped }.count == 1)
            precondition(model.items.filter { $0.result?.action == .repaired }.count == 1)
            try layout(model, name: "TrashResult")
            return
        }
        let good = URL(fileURLWithPath: arguments[1])
        let bad = URL(fileURLWithPath: arguments[2])
        let target = URL(fileURLWithPath: arguments[3], isDirectory: true)
        try layout(model, name: "Empty")
        model.add([good, bad, good])
        try await wait(model)
        precondition(model.items.count == 2 && model.pending == 2)
        try layout(model, name: "Ready")
        model.start()
        try await wait(model)
        precondition(model.finished == 1 && model.pending == 1)
        precondition(model.items[0].result?.url.pathExtension == "mp4" && model.items[1].failure != nil)
        precondition(model.items[0].result?.url.deletingLastPathComponent().path == good.deletingLastPathComponent().path)
        precondition(model.items[0].result?.action == .skipped)
        precondition(FileManager.default.fileExists(atPath: good.path))
        try layout(model, name: "Result")
        model.remove(model.items[1].id)
        precondition(model.items.count == 1 && model.pending == 0)
        model.clear()
        precondition(model.items.isEmpty)
        model.output = target
        model.mode = .original
        model.add([good])
        try await wait(model)
        model.keepSources = false
        model.start()
        model.stop()
        try await wait(model)
        precondition(model.pending == 1 && !model.cancelling && model.keepSources)
        model.start()
        try await wait(model)
        precondition(model.finished == 1 && model.items[0].result?.url.pathExtension == "wmv")
        precondition(model.items[0].result?.url.deletingLastPathComponent().path == target.path)
        try checkChangedFiles(in: target)
        print("通过  界面任务队列、去重、成功与错误状态、移除、取消、重试、保留原格式")
    }

    static func checkChangedFiles(in folder: URL) throws {
        let source = folder.appendingPathComponent("替换测试.ev4")
        let output = folder.appendingPathComponent("替换测试.mp4")
        for changed in [source, output] {
            try Data("before".utf8).write(to: source)
            try Data("before".utf8).write(to: output)
            let job = Job(source: source, subfolders: [], sourceVersion: FileVersion(source))
            let result = Completed(url: output, summary: "", savedVersion: FileVersion(output))
            var trash = SourceTrash()
            trash.enqueue(job, result: result, index: 0)
            try Data("edited".utf8).write(to: changed, options: .atomic)
            let status = trash.finish(stop: StopToken()) { _, _, error in precondition(error != nil) }
            precondition(status.failed == 1 && status.moved == 0)
            precondition(FileManager.default.fileExists(atPath: source.path))
        }
        print("通过  转换期间原文件或结果被替换时不移到废纸篓")
    }
}
