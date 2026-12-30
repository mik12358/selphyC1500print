import XCTest
@testable import SELPHYCP1500Print

/// What the printer says stops it (CPNP), before and during a print, and the question about the sheets loaded.
final class PrinterProblemTests: XCTestCase {
    private let selphy = "Canon SELPHY CP1500"

    private func status(state: UInt8 = 1, paper: UInt8 = 4, ink: UInt8 = 4, code: UInt32 = 0) throws -> CPNP.Status {
        var bytes = [UInt8](repeating: 0, count: 512)
        bytes[0] = state; bytes[2] = paper; bytes[3] = ink
        for index in 0..<4 { bytes[68 + index] = UInt8(truncatingIfNeeded: code >> (8 * UInt32(index))) }
        return try XCTUnwrap(CPNP.Status(bytes: bytes))
    }

    func testTheErrorIsReadFromTheStatus() throws {
        XCTAssertNil(try status().problem)
        XCTAssertEqual(try status(state: 241, code: 0x10102).problem, .paperCassetteMissing, "as measured on the owner's CP1500")
        XCTAssertEqual(try status(state: 241, code: 0x10201).problem, .inkUsedUp)
        XCTAssertEqual(try status(state: 241, code: 0xFF0104).problem, .paperJam)
        XCTAssertEqual(try status(state: 241, code: 0x12345).problem, .other)
        XCTAssertNil(try status(state: 2, code: 0x12345).problem, "a number never seen, from a printer that is not in error")
        XCTAssertEqual(try status(paper: 1).paper, .missing)
        XCTAssertEqual(try status(paper: 3).paper, .large)
        XCTAssertNil(try status(paper: 0).paper, "a value never seen is not a missing cassette")
    }

    func testEveryProblemHasItsOwnSentence() {
        let sentences = CPNP.Problem.allCases.map(\.explanation)
        XCTAssertEqual(Set(sentences).count, sentences.count)
        XCTAssertFalse(sentences.contains(""))
    }

    func testTheCassettesTellBeforePrinting() throws {
        func problem(paper: UInt8 = 4, ink: UInt8 = 4, code: UInt32 = 0, onPostcard: Bool = true) throws -> CPNP.Problem? {
            try status(state: code == 0 ? 1 : 241, paper: paper, ink: ink, code: code).problemBeforePrinting(onPostcard: onPostcard)
        }
        XCTAssertNil(try problem())
        XCTAssertNil(try problem(paper: 0, ink: 0), "not known: nothing is said")
        XCTAssertEqual(try problem(paper: 1), .paperCassetteMissing)
        XCTAssertEqual(try problem(ink: 1), .inkMissing)
        XCTAssertEqual(try problem(paper: 1, ink: 1), .cassettesMissing)
        XCTAssertEqual(try problem(paper: 3), .wrongPaperCassette)
        XCTAssertEqual(try problem(ink: 2), .wrongInk)
        XCTAssertNil(try problem(paper: 3, ink: 3, onPostcard: false), "an L print")
        XCTAssertEqual(try problem(paper: 1, code: 0x10101), .outOfPaper, "the error itself first")
        XCTAssertNil(try problem(code: 0x3FF05), "about an earlier picture")
    }

    func testThePrintersWordTakesThePlaceOfWhatTheQueueRemembers() throws {
        let queue = PrintQueue.Status(queue: "SELPHY", state: .idle, accepting: true, reasons: ["marker-supply-empty-error", "offline-report"], makeAndModel: "")
        XCTAssertEqual(PrintMonitor.problem(in: queue, of: "SELPHY"), tr("The ink cassette is used up or missing."))
        XCTAssertNil(PrintMonitor.problem(in: queue, of: "SELPHY", heard: try status(), onPostcard: true), "the printer says it is ready")
        XCTAssertEqual(PrintMonitor.problem(in: queue, of: "SELPHY", heard: try status(paper: 1), onPostcard: true),
                       CPNP.Problem.paperCassetteMissing.explanation)
        var paused = queue
        paused.state = .stopped
        let text = try XCTUnwrap(PrintMonitor.problem(in: paused, of: "SELPHY", heard: try status()))
        XCTAssertEqual(text, PrintQueue.explanation(of: ["paused"]))
        paused.accepting = false
        XCTAssertNotNil(PrintMonitor.problem(in: paused, of: "SELPHY", heard: try status()))
    }

    func testTheSameProblemIsSaidOnce() {
        XCTAssertEqual(PrintQueue.explanation(of: ["marker-supply-empty-error", "other-error"], problem: .inkMissing), CPNP.Problem.inkMissing.explanation)
        XCTAssertEqual(PrintQueue.explanation(of: ["input-tray-missing"], problem: .paperCassetteMissing), CPNP.Problem.paperCassetteMissing.explanation)
        XCTAssertEqual(PrintQueue.explanation(of: [], problem: .batteryFlat), CPNP.Problem.batteryFlat.explanation, "the print system is silent")
        XCTAssertEqual(PrintQueue.explanation(of: ["media-jam-error"], problem: .other), CPNP.Problem.paperJam.explanation)
        XCTAssertEqual(PrintQueue.explanation(of: ["paused"], problem: .other),
                       CPNP.Problem.other.explanation + " " + (PrintQueue.explanation(of: ["paused"]) ?? ""), "a paused queue does not hide the printer's problem")
        XCTAssertEqual(PrintQueue.explanation(of: ["media-jam-error"], problem: nil), CPNP.Problem.paperJam.explanation)
        XCTAssertNil(PrintQueue.explanation(of: [], problem: nil))

        var watch = PrintMonitor.ConnectionWatch()
        XCTAssertEqual(watch.progress(for: ["connecting-to-device"], answers: true, problem: .outOfPaper, at: .now),
                       .printing(CPNP.Problem.outOfPaper.explanation))
        XCTAssertEqual(watch.progress(for: ["connecting-to-device"], answers: true, at: .now), .connecting)
    }

    func testAnEarlierPictureIsNotThisOne() {
        var watch = PrintMonitor.ProblemWatch()
        watch.note(.pictureUnreadable)
        XCTAssertNil(watch.problem, "left from an earlier print")
        watch.note(nil)
        watch.note(.pictureUnreadable)
        XCTAssertEqual(watch.problem, .pictureUnreadable)
        var other = PrintMonitor.ProblemWatch()
        other.note(.outOfPaper)
        XCTAssertEqual(other.problem, .outOfPaper)
    }

    /// A printer not ready is asked once more before anything is said; one that is silent is not waited for twice.
    func testAFalseAlarmIsNotRaised() async throws {
        let missing = try status(paper: 1), ready = try status()
        func confirmed(_ answers: [CPNP.Status?]) async -> (CPNP.Status?, Int) {
            let left = Guarded(answers), asked = Guarded(0)
            let witness = PrinterWitness(state: {
                asked.withLock { $0 += 1 }
                return left.withLock { $0.isEmpty ? nil : $0.removeFirst() }
            }, finished: { _, _, _ in nil })
            let found = await PrintMonitor.confirmed(witness, onPostcard: true, after: .milliseconds(1))
            return (found, asked.withLock { $0 })
        }
        var (found, asked) = await confirmed([missing, ready])
        XCTAssertEqual(found, ready)
        XCTAssertEqual(asked, 2)
        (found, asked) = await confirmed([missing, nil])
        XCTAssertEqual(found, missing)
        (found, asked) = await confirmed([ready])
        XCTAssertEqual(found, ready)
        XCTAssertEqual(asked, 1)
        (found, asked) = await confirmed([nil])
        XCTAssertNil(found)
        XCTAssertEqual(asked, 1)
    }

    /// The cassette put back while the app checks before a print: the sheets are asked for, as at any other time.
    @MainActor
    func testACassettePutBackDuringTheCheckIsNoticed() async throws {
        let left = Guarded([try status(paper: 1), try status()]), told = Guarded([CPNP.Status]())
        let witness = PrinterWitness(state: { left.withLock { $0.isEmpty ? nil : $0.removeFirst() } }, finished: { _, _, _ in nil })
        _ = await PrintMonitor.confirmed(witness, onPostcard: true, after: .milliseconds(1)) { said in told.withLock { $0.append(said) } }
        let answers = told.withLock { $0 }
        XCTAssertEqual(answers.map(\.paper), [.missing, .postcard])
        let suite = "selphy-paper-check-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let reload = PaperReload(settings: AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))))
        for answer in answers { reload.note(answer, of: selphy) }
        XCTAssertTrue(reload.isAsking)
    }

    func testWhichPaperIsExpected() {
        for paper in ["", "Postcard", "Postcard.Fullbleed", "Postcard-fullbleed", "iso-a4"] { XCTAssertTrue(PrinterSetup.isForPostcard(paper), paper) }
        for paper in ["54x86mm", "89x119mm.Fullbleed", "89x119mm-fullbleed"] { XCTAssertFalse(PrinterSetup.isForPostcard(paper), paper) }
    }

    // MARK: The sheets loaded

    @MainActor
    func testTheSheetsAreAskedForWhenTheCassetteIsBack() throws {
        let suite = "selphy-paper-reload-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let reload = PaperReload(settings: settings)
        let there = CPNP.Status(paper: .postcard), out = CPNP.Status(paper: .missing), unknown = CPNP.Status()
        reload.note(there, of: selphy)
        XCTAssertFalse(reload.isAsking, "it was never taken out")
        reload.note(out, of: selphy)
        reload.note(unknown, of: selphy)
        reload.note(there, of: "Another SELPHY")
        XCTAssertFalse(reload.isAsking)
        reload.note(there, of: selphy)
        XCTAssertTrue(reload.isAsking)
        XCTAssertEqual(reload.sheets, 18)
        reload.sheets = 5
        reload.note(there, of: selphy)
        XCTAssertEqual(reload.sheets, 5, "the answer being given is left alone")
        reload.note(out, of: selphy)
        XCTAssertFalse(reload.isAsking, "taken out again")
        reload.note(there, of: selphy)
        XCTAssertTrue(reload.isAsking)
        reload.dismiss()
        reload.note(there, of: selphy)
        XCTAssertFalse(reload.isAsking, "asked once")
        reload.note(out, of: selphy)
        reload.note(there, of: selphy)
        settings.asksSheetsLoaded = false
        XCTAssertFalse(reload.isAsking, "turned off in Settings: the question goes too")
        settings.asksSheetsLoaded = true
        reload.neverAskAgain()
        XCTAssertFalse(AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))).asksSheetsLoaded)
        reload.note(out, of: selphy)
        reload.note(there, of: selphy)
        XCTAssertFalse(reload.isAsking)
    }
}
