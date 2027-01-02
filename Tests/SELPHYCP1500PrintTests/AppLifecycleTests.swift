import AppKit
import XCTest
@testable import SELPHYCP1500Print

@MainActor
final class AppLifecycleTests: XCTestCase {
    func testClosingTheLastWindowQuitsTheApp() {
        XCTAssertTrue(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
    }

    /// The window that asks how many sheets are loaded is a panel: closing it must not quit the app, and the app must not stay open,
    /// without windows, because of it. macOS decides that only in an app that runs, so a small one is made with the same kind of panel.
    func testAPanelDoesNotDecideWhenAnAppQuits() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-panel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("main.swift"), program = folder.appendingPathComponent("probe")
        try Self.probe.write(to: source, atomically: true, encoding: .utf8)
        func run(_ tool: String, _ arguments: [String]) throws -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = pipe
            try process.run()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, "\(tool): \(output)")
            return output
        }
        _ = try run("/usr/bin/xcrun", ["swiftc", "-swift-version", "5", source.path, "-o", program.path])
        let lines = try run(program.path, []).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines, ["window closed: 1", "panel closed, window open: 0", "window closed, panel open: 1", "panel closed, window in the Dock: 0"])
    }

    private static let probe = """
    import AppKit
    final class Delegate: NSObject, NSApplicationDelegate {
        var times = 0
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { times += 1; return false }
        func window() -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 300, height: 200), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            return window
        }
        func panel() -> NSPanel {
            let panel = NSPanel(contentRect: NSRect(x: 500, y: 100, width: 300, height: 200), styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.orderFrontRegardless()
            return panel
        }
        @MainActor func check() async {
            func wait() async { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            func count(_ name: String, _ change: () -> Void) async {
                times = 0
                change()
                await wait()
                print("\\(name): \\(times)")
            }
            var main = window()
            await wait()
            await count("window closed") { main.close() }
            main = window()
            var question = panel()
            await wait()
            await count("panel closed, window open") { question.performClose(nil) }
            question = panel()
            await wait()
            await count("window closed, panel open") { main.close() }
            main = window()
            await wait()
            main.miniaturize(nil)
            await wait()
            await count("panel closed, window in the Dock") { question.performClose(nil) }
            exit(0)
        }
        func applicationDidFinishLaunching(_ notification: Notification) { Task { await check() } }
    }
    let delegate = Delegate()
    NSApplication.shared.setActivationPolicy(.regular)
    NSApplication.shared.delegate = delegate
    NSApplication.shared.run()
    """
}
