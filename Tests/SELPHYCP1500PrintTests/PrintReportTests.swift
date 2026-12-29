import XCTest
@testable import SELPHYCP1500Print

/// What the status line says about a print, from the sheets sent to the last one out: a problem said
/// once must not be covered by "2 sheets printed." a minute later.
@MainActor
final class PrintReportTests: XCTestCase {
    private struct Stop: LocalizedError { var errorDescription: String? { "no toner" } }

    private func sheet(_ title: String, copies: Int = 1, isPDF: Bool = false) -> PrintService.SentSheet {
        PrintService.SentSheet(file: URL(fileURLWithPath: "/tmp/\(title).png"), title: title, printer: "SELPHY",
                               paper: PrinterSetup.borderlessPostcard, sentAt: Date(), copies: copies, isPDF: isPDF)
    }

    func testAPlainPrint() {
        let report = PrintReport(.sent([sheet("a"), sheet("b")]))
        XCTAssertEqual(report.sent, .init(text: "Sent 2 sheets to the printer.", kind: .success))
        XCTAssertEqual(report.printing(1, explanation: nil), .init(text: "Printing sheet 2 of 2…", kind: .progress))
        XCTAssertEqual(report.finished(notPrinted: [], unfollowed: 0), .init(text: "2 sheets printed.", kind: .success))
        XCTAssertEqual(PrintReport(.cancelled(sent: [])).sent, .init(text: "Printing cancelled.", kind: .info))
        XCTAssertEqual(PrintReport(.sent([sheet("a", isPDF: true)])).sent.text, PrintService.savedAsPDF)
    }

    /// The copies chosen in the print dialog are sheets of paper too.
    func testTheCopiesAreCounted() {
        let report = PrintReport(.sent([sheet("a", copies: 3), sheet("b", isPDF: true), sheet("c")]))
        XCTAssertEqual(report.sent.text, "Sent 4 sheets to the printer.")
        XCTAssertEqual(report.printing(0, explanation: nil).text, "Printing sheets 1–3 of 4…")
        XCTAssertEqual(report.printing(1, explanation: "No paper.").text, "Printing sheet 4 of 4… No paper.")
        XCTAssertEqual(report.notPrinted(0, reason: "No paper."), "Sheets 1–3 of 4 were not printed: No paper.")
        XCTAssertEqual(report.notPrinted(1, reason: "No paper."), "Sheet 4 of 4 was not printed: No paper.")
        XCTAssertEqual(report.finished(notPrinted: [], unfollowed: 0).text, "4 sheets printed.")
    }

    /// Over Wi-Fi the printer often does not answer for a few seconds: a problem only when it lasts.
    func testAPrinterThatDoesNotAnswerYetIsBeingReached() {
        var watch = PrintMonitor.ConnectionWatch()
        let start = ContinuousClock.now
        let unreachable = PrintMonitor.Progress.printing(PrintQueue.explanation(of: ["offline-report"]))
        XCTAssertEqual(watch.progress(for: [], at: start), .printing(nil))
        XCTAssertEqual(watch.progress(for: ["connecting-to-device"], at: start + .seconds(5)), .connecting)
        XCTAssertEqual(watch.progress(for: ["offline-report", "timed-out-warning"], at: start + .seconds(34)), .connecting)
        XCTAssertEqual(watch.progress(for: ["offline-report"], at: start + .seconds(35)), unreachable, "half a minute: a problem")
        XCTAssertEqual(watch.progress(for: [], at: start + .seconds(37)), .printing(nil))
        XCTAssertEqual(watch.progress(for: ["connecting-to-device"], at: start + .seconds(39)), .connecting, "counted from the start again")
        // What the user must do is said at once, alone.
        XCTAssertEqual(watch.progress(for: ["offline", "media-empty-error"], at: start + .seconds(41)),
                       .printing(PrintQueue.explanation(of: ["media-empty"])))
    }

    /// The print system may go on saying "offline" of a printer that answers.
    func testAPrinterThatAnswersIsNotCalledUnreachable() {
        var watch = PrintMonitor.ConnectionWatch()
        let start = ContinuousClock.now
        XCTAssertEqual(watch.progress(for: ["offline"], at: start), .connecting)
        XCTAssertEqual(watch.progress(for: ["offline"], answers: true, at: start + .seconds(40)), .printing(nil))
        XCTAssertEqual(watch.progress(for: ["connecting-to-device"], answers: true, at: start + .seconds(80)), .connecting)
        XCTAssertEqual(watch.progress(for: ["offline", "media-empty"], answers: true, at: start + .seconds(81)),
                       .printing(PrintQueue.explanation(of: ["media-empty"])))
        XCTAssertEqual(watch.progress(for: ["offline"], at: start + .seconds(90)), .connecting, "counted from when it stops answering")
        XCTAssertEqual(watch.progress(for: ["offline"], at: start + .seconds(120)), .printing(PrintQueue.explanation(of: ["offline"])))

        var evidence = PrintMonitor.Evidence()
        XCTAssertFalse(evidence.isAnswering, "not asked yet")
        evidence.note(answered: true)
        XCTAssertTrue(evidence.isAnswering)
        evidence.note(answered: false)
        XCTAssertFalse(evidence.isAnswering)
    }

    /// What the queue remembers of a printer that did not answer once is no reason to stop a print (owner's report, 2.1.0).
    func testBeforePrintingARememberedOfflineIsNoProblem() {
        func problem(_ reasons: [String], _ state: PrintQueue.Status.State = .idle, accepting: Bool? = true) -> String? {
            PrintMonitor.problem(in: .init(queue: "SELPHY", state: state, accepting: accepting, reasons: reasons, makeAndModel: ""), of: "SELPHY")
        }
        for reason in ["offline", "offline-report", "timed-out", "timed-out-warning", "shutdown", "connecting-to-device"] {
            XCTAssertNil(problem([reason]), reason)
        }
        XCTAssertNil(problem([]))
        // What the user must do is still said, alone.
        XCTAssertEqual(problem(["offline", "media-empty-error"]), tr("No paper: put paper in the cassette."))
        let paused = PrintQueue.explanation(of: ["paused"])
        XCTAssertNotNil(paused)
        XCTAssertEqual(problem(["offline", "paused"]), paused)
        XCTAssertEqual(problem(["offline"], .stopped), paused)
        XCTAssertNotNil(problem([], accepting: false))
    }

    func testTheMessagesWhileThePrinterIsReached() {
        let report = PrintReport(.sent([sheet("a", copies: 3), sheet("b")]), warnings: ["Another paper."])
        XCTAssertEqual(report.following(1, .connecting),
                       .init(text: "Connecting to the printer… (sheet 4 of 4) Another paper.", kind: .progress))
        XCTAssertEqual(report.connecting(0).text, "Connecting to the printer… (sheets 1–3 of 4) Another paper.")
        XCTAssertEqual(report.following(0, .printing("No paper.")), report.printing(0, explanation: "No paper."))
        XCTAssertNil(report.following(0, .completed))
    }

    /// A print that stopped half way, a warning: still said when the sheets sent are out.
    func testWhatMattersStaysToTheEnd() {
        let failed = PrintReport(.failed(Stop(), sent: [sheet("a")]))
        XCTAssertEqual(failed.sent, .init(text: "Printing stopped after 1 sheet: no toner", kind: .error))
        XCTAssertEqual(failed.finished(notPrinted: [], unfollowed: 0),
                       .init(text: "1 sheet printed. Printing stopped after 1 sheet: no toner", kind: .error))
        XCTAssertEqual(PrintReport(.failed(Stop(), sent: [])).sent, .init(text: "Printing failed: no toner", kind: .error))

        let warned = PrintReport(.sent([sheet("a")]), warnings: [nil, "Another paper."])
        XCTAssertEqual(warned.sent, .init(text: "Sent 1 sheet to the printer. Another paper.", kind: .warning))
        XCTAssertEqual(warned.printing(0, explanation: nil).text, "Printing sheet 1 of 1… Another paper.")
        XCTAssertEqual(warned.finished(notPrinted: [], unfollowed: 0), .init(text: "1 sheet printed. Another paper.", kind: .warning))
        XCTAssertEqual(warned.finished(notPrinted: ["Sheet 1 of 1 was not printed: jam."], unfollowed: 0),
                       .init(text: "Sheet 1 of 1 was not printed: jam. Another paper.", kind: .error))
    }

    /// A sheet that can no longer be followed: back to "sent", not "Printing…" for ever.
    func testASheetThatCannotBeFollowedGoesBackToSent() {
        let report = PrintReport(.sent([sheet("a"), sheet("b")]))
        XCTAssertEqual(report.finished(notPrinted: [], unfollowed: 1), report.sent)
    }

    /// The print system calls it done, the printer does not say so.
    func testASheetThePrinterDidNotConfirmIsToBeLookedAt() {
        let report = PrintReport(.sent([sheet("a", copies: 2), sheet("b")]))
        XCTAssertEqual(report.finished(notPrinted: [], unfollowed: 0, unconfirmed: [1]),
                       .init(text: "Sent 3 sheets to the printer. The printer did not confirm 1 sheet: check whether it came out.", kind: .warning))
        XCTAssertEqual(report.finished(notPrinted: ["Not printed."], unfollowed: 0, unconfirmed: [0]),
                       .init(text: "Not printed. The printer did not confirm 2 sheets: check whether they came out.", kind: .error))
    }

    /// When "completed" is believed.
    func testWhatThePrinterSaysCountsMoreThanThePrintSystem() {
        let now = ContinuousClock.now
        var evidence = PrintMonitor.Evidence()
        XCTAssertEqual(evidence.ending(printer: nil, at: now), .completed, "nothing against it")
        XCTAssertEqual(evidence.ending(printer: .cancelled, at: now), .failed(tr("The job was cancelled on the printer.")))
        XCTAssertEqual(evidence.ending(printer: .stopped, at: now), .failed(tr("The printer stopped the job.")))
        // A printer that never answers (USB, no permission) is not silent; one question lost means nothing.
        for _ in 0..<5 { evidence.note(answered: false) }
        XCTAssertFalse(evidence.isSilent)
        evidence.note(answered: true)
        evidence.note(answered: false)
        XCTAssertFalse(evidence.isSilent)
        XCTAssertEqual(evidence.ending(printer: nil, at: now), .completed)
        // Off and on again half way.
        evidence.note(answered: false)
        XCTAssertTrue(evidence.isSilent)
        evidence.note(answered: true)
        XCTAssertFalse(evidence.isSilent)
        XCTAssertEqual(evidence.ending(printer: nil, at: now), .unconfirmed)
        XCTAssertEqual(evidence.ending(printer: .printed, at: now), .unconfirmed)
        XCTAssertEqual(evidence.ending(printer: .printed, isTimed: true, at: now), .completed, "only the network was away")

        // Done a moment after the paper ran out: cancelled, not printed. Much later the paper was put back.
        var needy = PrintMonitor.Evidence()
        needy.note(reasons: ["offline-report", "paused"], at: now)
        XCTAssertEqual(needy.ending(printer: nil, at: now), .completed, "no need of the printer's")
        needy.note(reasons: ["media-empty-error"], at: now)
        XCTAssertEqual(needy.ending(printer: nil, at: now + .seconds(4)), .unconfirmed)
        XCTAssertEqual(needy.ending(printer: .printed, at: now + .seconds(4)), .completed)
        XCTAssertEqual(needy.ending(printer: nil, at: now + .seconds(50)), .completed)
    }

    func testWhereThePrinterIsAsked() {
        typealias Endpoint = PrinterWitness.Endpoint
        let one = Endpoint(deviceURI: "ipp://127.0.0.1:8632/ipp/print")
        XCTAssertEqual(one?.host, "127.0.0.1")
        XCTAssertEqual(one?.port, 8632)
        XCTAssertEqual(one?.path, "/ipp/print")
        XCTAssertEqual(one?.isEncrypted, false)
        XCTAssertEqual(Endpoint(deviceURI: "ipps://selphy.local/ipp/print")?.port, 631)
        XCTAssertEqual(Endpoint(deviceURI: "ipps://selphy.local/ipp/print")?.isEncrypted, true)
        XCTAssertNil(Endpoint(deviceURI: "socket://127.0.0.1:9"))
        XCTAssertNil(Endpoint(deviceURI: "usb://Canon/SELPHY"))
        XCTAssertNil(PrinterWitness(deviceURI: "usb://Canon/SELPHY"))
        XCTAssertNotNil(PrinterWitness(deviceURI: "ipp://127.0.0.1:8632/ipp/print"))
    }

    // MARK: The list of the main window

    func testRemovingThePhotoOnScreenShowsItsNeighbour() {
        let photos = ["a", "b", "c"].map { URL(fileURLWithPath: "/tmp/\($0).jpg") }
        XCTAssertEqual(ContentView.neighbour(of: photos[1], in: photos), photos[2])
        XCTAssertEqual(ContentView.neighbour(of: photos[2], in: photos), photos[1])
        XCTAssertNil(ContentView.neighbour(of: photos[0], in: [photos[0]]))
    }

    func testALongListOfNamesIsCutShort() {
        let photos = (1...5).map { URL(fileURLWithPath: "/tmp/\($0).jpg") }
        XCTAssertEqual(ContentView.names(of: photos), "1.jpg, 2.jpg, 3.jpg and 2 more")
        XCTAssertEqual(ContentView.names(of: Array(photos.prefix(3))), "1.jpg, 2.jpg, 3.jpg")
    }
}
