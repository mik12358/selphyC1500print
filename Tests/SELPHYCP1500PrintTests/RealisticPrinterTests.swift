import AppKit
import XCTest
@testable import SELPHYCP1500Print

/// What the app says of a sheet when things go wrong at the printer, tried without paper: the whole way through macOS's
/// print system, to a stand-in that answers over IPP and CPNP and can be cancelled, unreachable or switched off half way
/// (scripts/fake-selphy.py). How the real CP1500 lists its jobs is not known, so its answers are tried different, late and
/// missing. A good sheet must never be called lost, nor a lost one printed.
@MainActor
final class RealisticPrinterTests: XCTestCase {
    private static let queue = "Realistic_SELPHY_CP1500"
    private var folder = URL(fileURLWithPath: "/")
    private var remembered: PrintChoice { PrintChoice(printer: Self.queue, paper: "") }

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["SELPHY_TEST_REALISTIC"] != nil else {
            throw XCTSkip("no stand-in for the SELPHY (the CI sets it up)")
        }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-realistic-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if folder.path != "/" { try? FileManager.default.removeItem(at: folder) }
    }

    /// Prints the sheets together and follows each to its end, one after the other as the app does.
    private func endings(_ titles: [String]) async throws -> [PrintMonitor.Progress] {
        let sheet = folder.appendingPathComponent("sheet.png")
        try PrintRecordStore.write(PrintRaster.Bitmap(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight), to: sheet)
        let outcome = await PrintService().print(stored: titles.map { .init(file: sheet, title: "\($0) \(UUID().uuidString)") },
                                                 remembered: remembered, showsPanel: false, in: nil)
        XCTAssertEqual(outcome.printed.map(\.printer), titles.map { _ in Self.queue })
        var endings: [PrintMonitor.Progress] = []
        for (sheet, title) in zip(outcome.printed, titles) {
            let start = ContinuousClock.now
            var seen: [PrintMonitor.Progress] = []
            endings.append(await PrintMonitor.follow(sheet, every: .milliseconds(500), asking: .seconds(1)) { seen.append($0) })
            diagnostic("Format check (realistic, \(title)): \(seen) then \(endings.last!) after \(start.duration(to: .now))")
        }
        return endings
    }

    /// One test, one case after the other: an unreachable printer is so for every sheet.
    func testEverySheetEndsAsItDidOnThePrinter() async throws {
        // macOS may tell of the cancelling by itself, or call the job completed: the printer is asked then.
        let words = [tr("The job was cancelled on the printer."), tr("The job was cancelled.")].map { PrintMonitor.Progress.failed($0) }
        let cancelled = words[0]
        func endings(_ titles: [String]) async throws -> [PrintMonitor.Progress] {
            try await self.endings(titles).map { words.contains($0) ? cancelled : $0 }
        }
        let several = try await endings(["slow one", "cancelled slow", "slow three"])
        XCTAssertEqual(several, [.completed, cancelled, .completed], "several sheets, one cancelled on the printer")
        let late = try await endings(["late list", "cancelled late list"])
        XCTAssertEqual(late, [.completed, cancelled], "listed some seconds after the end")
        let namesake = try await endings(["old namesake"])
        XCTAssertEqual(namesake, [.completed], "a sheet with the same title cancelled an hour ago is not this one")
        // Longer than a job's name may be: the sheet is still found in the printer's list.
        let long = try await endings([String(repeating: "写真", count: 50)])
        XCTAssertEqual(long, [.completed], "a photo with a very long name")
        let gap = try await endings(["network gap"])
        XCTAssertEqual(gap, [.completed], "out of reach for a while, but printed")
        let cut = try await endings(["power cut"])
        XCTAssertEqual(cut, [.unconfirmed], "switched off half way")
        let after = try await endings(["slow again"])
        XCTAssertEqual(after, [.completed], "back to normal")
        try await checkImageOptimize()
        try await checkWhatThePrinterSays()
    }

    /// Image Optimize changed on the printer between two readings.
    private func checkImageOptimize() async throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["SELPHY_TEST_REALISTIC"])
        let mark = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("image-optimize")
        defer { try? FileManager.default.removeItem(at: mark) }
        let reader = PrinterSettingsReader(settings: try interfaceSettings(profile: false), printers: { [Self.queue] })
        for isOn in [false, true, false] {
            if isOn { try Data().write(to: mark) } else { try? FileManager.default.removeItem(at: mark) }
            let state = await reader.read()
            XCTAssertEqual(state, .read(.init(imageOptimize: isOn, finish: .satin, paper: .postcard, ink: .postcard), printer: Self.queue))
        }
    }

    /// The paper cassette taken out and put back before a print, then an error the print system knows nothing of.
    private func checkWhatThePrinterSays() async throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["SELPHY_TEST_REALISTIC"])
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let out = folder.appendingPathComponent("paper-out"), error = folder.appendingPathComponent("cpnp-error")
        defer { for file in [out, error] { try? FileManager.default.removeItem(at: file) } }
        let reload = PaperReload(settings: try interfaceSettings(profile: false))
        PrintMonitor.heard = reload.note
        defer { PrintMonitor.heard = nil }
        func problem() async -> String? { await PrintMonitor.problemBeforePrinting(Self.queue, onPostcard: true) }
        let ready = await problem()
        XCTAssertNil(ready)
        try Data().write(to: out)
        let missing = await problem()
        XCTAssertEqual(missing, CPNP.Problem.paperCassetteMissing.explanation)
        XCTAssertFalse(reload.isAsking)
        try FileManager.default.removeItem(at: out)
        let back = await problem()
        XCTAssertNil(back)
        XCTAssertTrue(reload.isAsking, "the cassette is back: how many sheets?")
        try Data("0x10201".utf8).write(to: error)
        let ink = await problem()
        XCTAssertEqual(ink, CPNP.Problem.inkUsedUp.explanation)
    }

    /// Odd answers to "which jobs have finished?": none keeps the app waiting, none makes a good sheet a lost one.
    func testOddAnswersAreNoAnswer() async throws {
        let sent = Date()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for kind in ["silent", "broken", "garbage", "refused", "empty", "old", "untimed", "recent"] {
                group.addTask {
                    // The first stand-in: the other one is out of reach at times.
                    let endpoint = try XCTUnwrap(PrinterWitness.Endpoint(deviceURI: "ipp://127.0.0.1:8632/ipp/\(kind)"))
                    let start = ContinuousClock.now
                    let found = await Task.detached { endpoint.finished("sheet", since: sent, excluding: []) }.value
                    let expected: PrinterWitness.Finished? = switch kind {
                    case "untimed": .init(job: 7, ending: .cancelled)
                    case "recent": .init(job: 7, ending: .cancelled, isTimed: true)
                    default: nil
                    }
                    XCTAssertEqual(found, expected, kind)
                    XCTAssertLessThan(start.duration(to: .now), .seconds(20), kind)
                }
            }
            try await group.waitForAll()
        }
    }
}
