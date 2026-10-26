import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--eval"), flag + 1 < args.count {
            evalFromCommandLine(path: args[flag + 1])
        } else {
            RunaiJsApp.main()
        }
    }

    /// `RunaiJs --eval file.js` (or `file.ts`) prints type errors and each line's output,
    /// waits briefly for timers and promises, then exits. Handy for testing the engine.
    private static func evalFromCommandLine(path: String) {
        guard let source = try? String(contentsOfFile: path, encoding: .utf8) else {
            FileHandle.standardError.write(Data("Can't read \(path)\n".utf8))
            exit(1)
        }
        let evaluator = Evaluator()
        var entries: [OutputEntry] = []
        evaluator.onOutput = { _, entry in entries.append(entry) }
        let language: Language = path.hasSuffix(".ts") ? .typescript : .javascript
        var diagnostics: [Diagnostic] = []
        TypeChecker().check(source, language: language) { diagnostics = $0 }
        evaluator.evaluate(source, language: language, run: 1) { duration in
            print(String(format: "sync part: %.1f ms", duration * 1000))
        }
        // `--stop-after 0.5` presses Stop after half a second.
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--stop-after"), flag + 1 < args.count, let delay = Double(args[flag + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { evaluator.stop() }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(3))
        for diagnostic in diagnostics {
            print("\(diagnostic.line)\ttype\t\(diagnostic.text) ts(\(diagnostic.code))")
        }
        for entry in entries.sorted(by: { $0.line < $1.line }) {
            print("\(entry.line)\t\(entry.kind.rawValue)\t\(entry.text)")
        }
        exit(0)
    }
}

struct RunaiJsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(NetworkGuard.allowLocalKey) private var allowLocalNetwork = false
    @StateObject private var model = PlaygroundModel()

    var body: some Scene {
        WindowGroup("RunaiJs") {
            ContentView(model: model)
                .frame(minWidth: 700, minHeight: 400)
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.showsSettings = true }
                    .keyboardShortcut(",")
            }
            // Tabs replace windows: ⌘T and ⌘W act on tabs.
            CommandGroup(replacing: .newItem) {
                Button("New Tab") { model.newTab() }
                    .keyboardShortcut("t")
                Button("Close Tab") { model.requestCloseTab(model.activeTabID) }
                    .keyboardShortcut("w")
            }
            CommandGroup(replacing: .saveItem) {}
            CommandGroup(after: .windowArrangement) {
                Button("Show Next Tab") { model.selectNeighborTab(1) }
                    .keyboardShortcut(.tab, modifiers: .control)
                Button("Show Previous Tab") { model.selectNeighborTab(-1) }
                    .keyboardShortcut(.tab, modifiers: [.control, .shift])
            }
            CommandMenu("Run") {
                Button("Run") { model.run() }
                    .keyboardShortcut("r")
                Button("Stop") { model.stop() }
                    .keyboardShortcut(".")
                    .disabled(!model.isRunning)
                Toggle("Auto-run", isOn: $model.autoRun)
                Button("Clear Results") { model.clearOutput() }
                    .keyboardShortcut("k")
                Divider()
                // Off by default: see NetworkGuard.
                Toggle("Allow Requests to Local Network", isOn: $allowLocalNetwork)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (`swift run`) rather than from the .app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // `--type "text"` types text at the end of the editor, a key at a time, as if from
        // the keyboard (used with --snapshot to test suggestions).
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--type"), flag + 1 < args.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard let editor = Self.editor() else { return }
                editor.moveToEndOfDocument(nil)
                editor.insertNewline(nil)
                for (i, character) in args[flag + 1].enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(i)) {
                        editor.insertText(String(character), replacementRange: editor.selectedRange())
                    }
                }
            }
        }

        // `--hover 42` shows hover info for the 42nd character of the code, as if the mouse rested there.
        if let flag = args.firstIndex(of: "--hover"), flag + 1 < args.count, let index = Int(args[flag + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                Self.editor()?.onHover(index)
            }
        }

        // `--snapshot out.png` renders the window to a PNG and quits (used for testing).
        if let flag = args.firstIndex(of: "--snapshot"), flag + 1 < args.count {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if let window = Self.mainWindow, let view = window.contentView?.superview,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    // Popups (suggestions, hover, settings) are separate windows: draw them on top.
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    for child in NSApp.windows where child !== window && child.isVisible && window.frame.intersects(child.frame) {
                        guard let content = child.contentView,
                              let childRep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { continue }
                        content.cacheDisplay(in: content.bounds, to: childRep)
                        let origin = NSPoint(x: child.frame.minX - window.frame.minX, y: child.frame.minY - window.frame.minY)
                        childRep.draw(in: NSRect(origin: origin, size: child.frame.size))
                    }
                    NSGraphicsContext.restoreGraphicsState()
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[flag + 1]))
                }
                NSApp.terminate(nil)
            }
        }
    }

    /// The playground window (popups and the settings popover are windows too, but untitled).
    private static var mainWindow: NSWindow? { NSApp.windows.first { $0.styleMask.contains(.titled) } }

    private static func editor() -> EditorTextView? {
        func find(_ view: NSView) -> EditorTextView? {
            view as? EditorTextView ?? view.subviews.lazy.compactMap(find).first
        }
        return mainWindow?.contentView.flatMap(find)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
