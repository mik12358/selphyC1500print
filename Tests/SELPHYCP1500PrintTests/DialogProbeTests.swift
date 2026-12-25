import AppKit
import XCTest
@testable import SELPHYCP1500Print

/// Throwaway: the real print dialog, seen and confirmed.
@MainActor
final class DialogProbeTests: XCTestCase {
    func testDialog() async throws {
        guard let shots = ProcessInfo.processInfo.environment["SELPHY_DIALOG_PROBE"] else { throw XCTSkip("probe") }
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.finishLaunching()
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1000, height: 760), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        let name = try XCTUnwrap(NSPrinter.printerNames.first(where: PrinterSetup.isSELPHY))
        var picture = PrintRaster.Bitmap(white: 900, 1350)
        for y in 0..<1350 { for x in 0..<900 { picture.pixels[(y * 900 + x) * 4] = UInt8(x * 255 / 900); picture.pixels[(y * 900 + x) * 4 + 1] = UInt8(y * 255 / 1350) } }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dialog-\(UUID().uuidString).png")
        try PrintRecordStore.write(picture, to: url)
        let service = PrintService()
        for round in ["cancel", "print"] {
            let task = Task { await service.print(files: [url], fit: .fill, remembered: PrintChoice(printer: name, paper: ""), showsPanel: true, in: window) }
            for second in 1...10 {
                try await Task.sleep(for: .seconds(1))
                print("probe \(round) \(second): sheet \(String(describing: window.attachedSheet)) current \(NSPrintOperation.current != nil)")
                if second == 8 {
                    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-t", "png", "\(shots)/\(round).png"]
                    try p.run(); p.waitUntilExit()
                }
            }
            let sheet = window.attachedSheet
            let code: (UInt16, String) = round == "print" ? (36, "\r") : (53, "\u{1b}")
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: sheet?.windowNumber ?? window.windowNumber, context: nil, characters: code.1,
                                                charactersIgnoringModifiers: code.1, isARepeat: false, keyCode: code.0) { NSApplication.shared.sendEvent(event) }
            }
            try await Task.sleep(for: .seconds(4))
            if let left = window.attachedSheet {
                print("probe \(round): still open, ending the sheet")
                window.endSheet(left, returnCode: round == "print" ? .OK : .cancel)
            }
            let outcome = await task.value
            switch outcome {
            case .sent(let sheets): print("probe \(round) outcome sent", sheets.map { "\($0.printer) \($0.paper) job \(String(describing: $0.job)) copies \($0.copies) area \(String(describing: $0.area))" })
            case .cancelled: print("probe \(round) outcome cancelled")
            case .failed(let error, _): print("probe \(round) outcome failed \(error)")
            }
        }
    }
}
