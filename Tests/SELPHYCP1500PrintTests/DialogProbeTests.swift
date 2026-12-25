import AppKit
import XCTest
@testable import SELPHYCP1500Print

/// Throwaway: the real print dialog, used with the mouse.
@MainActor
final class DialogProbeTests: XCTestCase {
    private func click(_ x: CGFloat, _ y: CGFloat) async throws {
        // Coordinates of the 800-dot-wide screenshot.
        let k = NSScreen.screens[0].frame.width / 800, p = CGPoint(x: x * k, y: y * k)
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            try await pump(0.150)
        }
    }
    /// The events, as a running application takes them.
    private func pump(_ seconds: Double) async throws {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            while let event = NSApplication.shared.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) { NSApplication.shared.sendEvent(event) }
            try await Task.sleep(for: .milliseconds(20))
        } while Date() < end
    }
    private func key(_ code: CGKeyCode) async throws {
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.post(tap: .cghidEventTap); try await pump(0.080) }
    }
    private func shot(_ name: String, _ shots: String) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-t", "png", "\(shots)/\(name).png"]
        try p.run(); p.waitUntilExit()
    }

    func testDialog() async throws {
        guard let shots = ProcessInfo.processInfo.environment["SELPHY_DIALOG_PROBE"] else { throw XCTSkip("probe") }
        print("probe trusted \(AXIsProcessTrusted()) screen \(NSScreen.screens[0].frame)")
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.finishLaunching()
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1000, height: 760), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        try await pump(2)
        let name = try XCTUnwrap(NSPrinter.printerNames.first(where: PrinterSetup.isSELPHY))
        var picture = PrintRaster.Bitmap(white: 900, 1350)
        for y in 0..<1350 { for x in 0..<900 { picture.pixels[(y * 900 + x) * 4] = UInt8(x * 255 / 900); picture.pixels[(y * 900 + x) * 4 + 1] = UInt8(y * 255 / 1350) } }
        for round in ["print", "gray", "pdf"] {
            let service = PrintService()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(round).png")
            try? FileManager.default.removeItem(at: url)
            try PrintRecordStore.write(picture, to: url)
            let task = Task { await service.print(files: [url], fit: .fill, remembered: PrintChoice(printer: name, paper: ""), showsPanel: true, in: window) }
            try await pump(7)
            if round == "gray" { try await click(661, 387); try await pump(2) }
            if round == "pdf" {
                try await click(358, 506); try await pump(4)
                try shot("pdf", shots)
                try await key(36)
            } else {
                try shot(round, shots)
                try await click(671, 506)
            }
            try await pump(6)
            if let left = window.attachedSheet {
                try shot("\(round)-left", shots)
                print("probe \(round): STILL OPEN, cancelling")
                window.endSheet(left, returnCode: .cancel)
            }
            switch await task.value {
            case .sent(let sheets):
                print("probe \(round) outcome sent", sheets.map { "\($0.printer) \($0.paper) job \(String(describing: $0.job)) copies \($0.copies) pdf \($0.isPDF) raster \($0.raster?.width ?? 0)" })
            case .cancelled: print("probe \(round) outcome cancelled")
            case .failed(let error, _): print("probe \(round) outcome failed \(error)")
            }
            try await pump(2)
        }
    }
}
