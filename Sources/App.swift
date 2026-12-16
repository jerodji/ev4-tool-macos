import AppKit
import SwiftUI

@main
enum EV4Tool {
    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "--cli" {
            exit(Command.run(Array(arguments.dropFirst())))
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = QueueModel()
    private var window: NSWindow?
    private var waitingForExit = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        let main = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 750, height: 545),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable],
                            backing: .buffered, defer: false)
        main.title = "EV4 转换器"
        main.titleVisibility = .hidden
        main.titlebarAppearsTransparent = true
        main.isReleasedWhenClosed = false
        main.contentMinSize = NSSize(width: 630, height: 500)
        main.contentView = NSHostingView(rootView: ConverterView(model: model))
        main.setContentSize(NSSize(width: 750, height: 545))
        main.delegate = self
        main.center()
        window = main
        main.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        window?.makeKeyAndOrderFront(nil)
        model.add(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !model.busy { return true }
        NSApp.terminate(nil)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if waitingForExit { return .terminateLater }
        guard model.busy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "停止当前任务并退出？"
        alert.informativeText = "已经完成的文件会保留，正在处理的临时文件将被清理。"
        alert.addButton(withTitle: "继续处理")
        alert.addButton(withTitle: "停止并退出")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        guard model.busy else { return .terminateNow }
        waitingForExit = true
        model.onIdle = { sender.reply(toApplicationShouldTerminate: true) }
        model.stop()
        return .terminateLater
    }

    @objc private func choose() { model.pick() }
    @objc private func showOutput() { model.showFolder() }
    @objc private func showNotices() {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("Notices") { NSWorkspace.shared.open(url) }
    }

    private func makeMenu() {
        let bar = NSMenu()
        func menu(_ name: String) -> NSMenu {
            let item = NSMenuItem()
            bar.addItem(item)
            let submenu = NSMenu(title: name)
            item.submenu = submenu
            return submenu
        }
        let app = menu("EV4 转换器")
        app.addItem(withTitle: "关于 EV4 转换器", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "第三方组件许可", action: #selector(showNotices), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 EV4 转换器", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 EV4 转换器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu("文件")
        file.addItem(withTitle: "添加文件或文件夹…", action: #selector(choose), keyEquivalent: "o").target = self
        file.addItem(withTitle: "打开输出目录", action: #selector(showOutput), keyEquivalent: "O").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("编辑")
        for (title, action, key) in [("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
                                     ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let windows = menu("窗口")
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = bar
    }
}
