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
        let view = ConverterView(model: model).frame(width: 750, height: 545)
            .environment(\.colorScheme, .light)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 750, height: 545)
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
        let good = URL(fileURLWithPath: arguments[1])
        let bad = URL(fileURLWithPath: arguments[2])
        let model = QueueModel()
        let target = URL(fileURLWithPath: arguments[3], isDirectory: true)
        model.output = target
        try layout(model, name: "Empty")
        model.add([good, bad, good])
        try await wait(model)
        precondition(model.items.count == 2 && model.pending == 2)
        try layout(model, name: "Ready")
        model.start()
        try await wait(model)
        precondition(model.finished == 1 && model.pending == 1)
        precondition(model.items[0].result?.url.pathExtension == "mp4" && model.items[1].failure != nil)
        try layout(model, name: "Result")
        model.remove(model.items[1].id)
        precondition(model.items.count == 1 && model.pending == 0)
        model.clear()
        precondition(model.items.isEmpty)
        model.mode = .original
        model.add([good])
        try await wait(model)
        model.start()
        model.stop()
        try await wait(model)
        precondition(model.pending == 1 && !model.cancelling)
        model.start()
        try await wait(model)
        precondition(model.finished == 1 && model.items[0].result?.url.pathExtension == "wmv")
        print("通过  界面任务队列、去重、成功与错误状态、移除、取消、重试、保留原格式")
    }
}
