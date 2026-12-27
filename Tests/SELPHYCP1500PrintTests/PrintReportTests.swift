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
