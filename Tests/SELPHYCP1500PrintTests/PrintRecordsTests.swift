import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import SELPHYCP1500Print

/// The print queue, the history and the supplies count (release 1.2). Each test has its own folder.
@MainActor
final class PrintRecordsTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-records-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A raster with a different value on every dot (so that any change shows).
    private func noisyBitmap(width: Int = 59, height: Int = 87, seed: UInt64 = 7) -> PrintRaster.Bitmap {
        var state = seed
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in pixels.indices where index % 4 != 3 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            pixels[index] = UInt8(truncatingIfNeeded: state >> 33)
        }
        return PrintRaster.Bitmap(width: width, height: height, pixels: pixels)
    }

    private func record(_ title: String, state: PrintRecord.State, sent: Date? = nil,
                        area: PrintRaster.PixelRect = .init(x: 0, y: 0, width: 59, height: 87)) -> PrintRecord {
        PrintRecord(title: title, photos: ["\(title).jpg"], intent: RenderingIntent.perceptual.rawValue, blackPointCompensation: true,
                    profile: "ICC-Profile165-CP1500.icc", layout: 1, fit: PrintFit.fit.rawValue, printer: "Canon SELPHY CP1500",
                    paper: PrinterSetup.borderlessPostcard, area: area, created: sent ?? Date(), state: state, sent: sent)
    }

    // MARK: Supplies

    func testSuppliesCountDownGiveBackAndNeverGoBelowZeroOrAboveTheCassette() {
        var supplies = Supplies()
        supplies.consume(3)
        XCTAssertNil(supplies.inkLeft, "nothing loaded: nothing counted")
        XCTAssertNil(supplies.shortage(for: 100))
        supplies.loadInk(prints: 36)
        supplies.loadPaper(sheets: 40)
        XCTAssertEqual(supplies.paperLeft, 18, "the paper cassette takes up to 18 sheets")
        supplies.consume(2)
        XCTAssertEqual(supplies.inkLeft, 34)
        XCTAssertEqual(supplies.paperLeft, 16)
        supplies.giveBack()
        XCTAssertEqual(supplies.inkLeft, 35)
        supplies.giveBack(5)
        XCTAssertEqual(supplies.inkLeft, 36, "never more than the cassette had")
        XCTAssertEqual(supplies.paperLeft, 18)
        supplies.consume(50)
        XCTAssertEqual(supplies.inkLeft, 0)
        XCTAssertEqual(supplies.paperLeft, 0)
        XCTAssertNotNil(supplies.shortage(for: 1))
        supplies.loadInk(prints: 54)
        supplies.loadPaper(sheets: 18)
        XCTAssertNil(supplies.shortage(for: 18))
        XCTAssertNotNil(supplies.shortage(for: 19), "19 sheets do not fit in an 18-sheet cassette")
        // 3 + 2 sent, 1 then 5 given back (never below zero: 0), then 50 sent.
        XCTAssertEqual(supplies.printedSinceReset, 50, "every sheet sent counts, given back ones do not")
        supplies.resetCount(at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(supplies.printedSinceReset, 0)
        XCTAssertEqual(supplies.resetDate, Date(timeIntervalSince1970: 0))
    }

    /// Sheets sent beyond what was left are not given back when they do not print.
    func testNoMoreIsGivenBackThanWasTaken() throws {
        var supplies = Supplies()
        supplies.loadInk(prints: 36)
        supplies.correctInk(to: 3)
        supplies.loadPaper(sheets: 3)
        for _ in 0..<10 { supplies.consume() }
        for _ in 0..<7 { supplies.giveBack() }
        XCTAssertEqual(supplies.inkLeft, 0, "3 left, 10 sent, 7 not printed")
        XCTAssertEqual(supplies.paperLeft, 0)
        supplies.giveBack()
        XCTAssertEqual(supplies.inkLeft, 1)
        let kept = try JSONDecoder().decode(Supplies.self, from: JSONEncoder().encode(supplies))
        XCTAssertEqual(kept, supplies)
        // A count kept by an earlier version.
        let old = try JSONDecoder().decode(Supplies.self, from: Data(#"{"inkLeft": 5, "inkCapacity": 36, "printedSinceReset": 2}"#.utf8))
        XCTAssertEqual(old.inkLeft, 5)
        XCTAssertNil(old.inkOwed)
    }

    /// Six sheets sent with two in the cassette: it is filled, and the answer comes late. What came out meanwhile counts.
    @MainActor
    func testTheSheetsLoadedAreCountedFromWhenTheCassetteCameBack() throws {
        let suite = "selphy-paper-count-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))), selphy = "Canon SELPHY CP1500"
        for late in [false, true] {
            let store = PrintRecordStore(folder: folder.appendingPathComponent("late-\(late)")), reload = PaperReload(settings: settings, store: store)
            func send() throws -> UUID { try store.add(record("s", state: .sent, sent: Date()), sheet: noisyBitmap()).id }
            func refill() {
                reload.note(CPNP.Status(paper: .missing), of: selphy)
                reload.note(CPNP.Status(paper: .postcard), of: selphy)
            }
            store.loadPaper(sheets: 2)
            var sheets = try (0..<8).map { _ in try send() }
            for _ in 0..<2 { store.markEnded(sheets.removeFirst(), .completed) }
            refill()
            XCTAssertTrue(reload.isAsking)
            if !late { reload.answer(18) }
            for _ in 0..<3 { store.markEnded(sheets.removeFirst(), .completed) }
            store.markEnded(sheets.removeFirst(), .failed("jam"))
            sheets.append(try send())
            if late { reload.answer(18) }
            XCTAssertFalse(reload.isAsking)
            XCTAssertEqual(store.supplies.paperLeft, 12, "late: \(late): 6 were to come, one failed, one more was sent")
            for id in sheets { store.markEnded(id, .completed) }
            XCTAssertEqual(store.supplies.paperLeft, 12)
            XCTAssertNil(store.supplies.takenSinceReload)
            // Filled again, with no answer; then the user says it in the print queue's window.
            refill()
            _ = try send()
            reload.dismiss()
            XCTAssertNil(store.supplies.takenSinceReload)
            XCTAssertEqual(store.supplies.paperLeft, 11)
            store.loadPaper(sheets: 10)
            XCTAssertEqual(store.supplies.paperLeft, 9)
            // Taken out again while it asks: the count starts from the last time it came back.
            refill()
            _ = try send()
            refill()
            _ = try send()
            reload.answer(18)
            XCTAssertEqual(store.supplies.paperLeft, 15, "three are on their way")
        }
    }

    /// The paper ends part of the way through a sheet's copies: those already out took none of the new paper.
    func testCopiesAlreadyOutAreNotTakenFromTheNewPaper() throws {
        let store = PrintRecordStore(folder: folder)
        store.updateSupplies { $0.loadInk(prints: 36); $0.loadPaper(sheets: 3) }
        func send(_ copies: Int) throws -> UUID {
            let queued = try store.add(record("c\(copies)", state: .queued), sheet: noisyBitmap())
            store.markSent(queued.id, printer: "Canon SELPHY CP1500", paper: "Postcard", copies: copies)
            return queued.id
        }
        let five = try send(5), two = try send(2)
        XCTAssertEqual(store.supplies.paperOwed, 4)
        store.cassetteIsBack()
        XCTAssertEqual(store.record(five)?.copiesOut, 3)
        store.loadPaper(sheets: 18, whenCassetteCameBack: true)
        XCTAssertEqual(store.supplies.paperLeft, 14, "two of the five copies, and both of the other sheet")
        store.markEnded(five, .failed("jam"))
        XCTAssertEqual(store.supplies.paperLeft, 16, "only those that did not come out are given back")
        XCTAssertEqual(store.supplies.inkLeft, 31)
        store.markEnded(two, .completed)
        // The count does not say when the paper ended (there was enough by it): the sheet is taken whole.
        let four = try send(4)
        store.loadPaper(sheets: 18)
        XCTAssertNil(store.record(four)?.copiesOut)
        XCTAssertEqual(store.supplies.paperLeft, 14)
        XCTAssertEqual(PrintRecordStore(folder: folder).supplies, store.supplies)
        // A sheet printed again starts from nothing.
        XCTAssertNil(try store.duplicate(five, as: .queued).copiesOut)
    }

    /// A cassette filled while sheets are still to come out is used by them too.
    func testANewCassetteServesTheSheetsStillToComeOut() throws {
        let store = PrintRecordStore(folder: folder)
        store.loadPaper(sheets: 18)
        var sheets: [PrintRecord] = []
        for number in 0..<3 {
            let queued = try store.add(record("q\(number)", state: .queued), sheet: noisyBitmap())
            store.markSent(queued.id, printer: "Canon SELPHY CP1500", paper: "Postcard", copies: 10)
            sheets.append(queued)
        }
        XCTAssertEqual(store.supplies.paperLeft, 0)
        store.markEnded(sheets[0].id, .completed)
        store.markEnded(sheets[1].id, .unconfirmed)
        store.loadPaper(sheets: 18)
        store.loadInk(prints: 54)
        XCTAssertEqual(store.supplies.paperLeft, 8, "10 of the 18 are for the last sheet's copies")
        XCTAssertEqual(store.supplies.inkLeft, 44)
        store.markEnded(sheets[2].id, .failed("jam"))
        XCTAssertEqual(store.supplies.paperLeft, 18)
        XCTAssertEqual(store.supplies.inkLeft, 54)
    }

    func testASheetNotConfirmedStaysSentWithTheReason() throws {
        let store = PrintRecordStore(folder: folder)
        let first = try store.add(record("a", state: .sent, sent: Date()), sheet: noisyBitmap())
        let second = try store.add(record("b", state: .sent, sent: Date()), sheet: noisyBitmap())
        XCTAssertTrue(store.record(first.id)?.isOnTheWay ?? false)
        store.setJob(42, for: first.id)
        store.markEnded(first.id, .unconfirmed)
        store.markEnded(second.id, .unknown)
        let reopened = PrintRecordStore(folder: folder)
        for id in [first.id, second.id] {
            XCTAssertEqual(reopened.record(id)?.state, .sent)
            XCTAssertFalse(reopened.record(id)?.isOnTheWay ?? true)
        }
        XCTAssertEqual(reopened.record(first.id)?.job, 42)
        XCTAssertNotNil(reopened.record(first.id)?.problem)
        XCTAssertNil(reopened.record(second.id)?.problem)
    }

    /// Too old to be looked for: no longer counted as on its way.
    func testASheetOfLongAgoIsNotFollowedAgain() throws {
        let store = PrintRecordStore(folder: folder)
        let old = try store.add(record("a", state: .sent, sent: Date(timeIntervalSinceNow: -8 * 24 * 3600)), sheet: noisyBitmap())
        let model = PrintQueueModel(store: store)
        XCTAssertTrue(model.resumeFollowing().isEmpty)
        XCTAssertFalse(store.record(old.id)?.isOnTheWay ?? true)
        XCTAssertEqual(store.record(old.id)?.state, .sent)
    }

    /// A sheet being printed again is not let go of by the prints made meanwhile.
    func testASheetBeingPrintedAgainIsKept() throws {
        let store = PrintRecordStore(folder: folder, keptSheets: 1)
        let old = try store.add(record("old", state: .printed, sent: Date(timeIntervalSince1970: 1000)), sheet: noisyBitmap())
        store.hold(old.id)
        try store.add(record("new", state: .printed, sent: Date(timeIntervalSince1970: 2000)), sheet: noisyBitmap())
        XCTAssertTrue(store.record(old.id)?.hasSheet ?? false)
        XCTAssertNoThrow(try store.duplicate(old.id, as: .sent, job: 7, at: Date(timeIntervalSince1970: 3000)))
        XCTAssertEqual(store.history.first?.job, 7)
        store.release(old.id)
        XCTAssertFalse(store.record(old.id)?.hasSheet ?? true)
    }

    /// Black point compensation is always applied by Perceptual and Saturation with the built-in
    /// profile (ICC v4): a record of an earlier version, which kept the setting, says so too.
    func testTheHistorySaysTheBlackPointCompensationApplied() {
        var older = record("older", state: .printed)
        older.blackPointCompensation = false
        XCTAssertFalse(older.appliedBlackPointCompensation, "another profile: as it was set")
        older.profile = BuiltInProfile.fileName
        XCTAssertTrue(older.appliedBlackPointCompensation)
        older.intent = RenderingIntent.relativeColorimetric.rawValue
        XCTAssertFalse(older.appliedBlackPointCompensation)
    }

    // MARK: Store

    func testThePhotoPrismPhotosSentToThePrinterAreKnownAfterARestart() throws {
        let store = PrintRecordStore(folder: folder)
        var queued = record("queued", state: .queued)
        queued.photoPrism = ["p-queued"]
        var sent = record("sent", state: .sent, sent: Date(timeIntervalSince1970: 1_000))
        sent.photoPrism = ["p-a", nil]
        var later = record("later", state: .sent, sent: Date(timeIntervalSince1970: 2_000))
        later.photoPrism = ["p-a"]
        later.immich = ["i-a"]
        var failed = record("failed", state: .sent, sent: Date())
        failed.photoPrism = ["p-failed"]
        let added = try [queued, sent, later, failed].enumerated().map { index, sheet in
            try store.add(sheet, sheet: noisyBitmap(seed: UInt64(index + 10)))
        }
        store.markFinished(added[3].id, printed: false)
        store.markFinished(added[2].id, printed: true)
        XCTAssertEqual(store.prints(from: .photoPrism), ["p-a": Date(timeIntervalSince1970: 2_000)],
                       "queued and failed sheets do not count; the last time printed is kept")
        XCTAssertEqual(PrintRecordStore(folder: folder).prints(from: .photoPrism), store.prints(from: .photoPrism))
        XCTAssertEqual(PrintRecordStore(folder: folder).prints(from: .immich), ["i-a": Date(timeIntervalSince1970: 2_000)], "Immich's apart")
        // A history written before 1.3 has no PhotoPrism photos: it still reads.
        XCTAssertNil(record("old", state: .printed).photoPrism)
    }

    func testTheQueueTheHistoryAndTheSuppliesSurviveARestart() throws {
        let store = PrintRecordStore(folder: folder)
        store.updateSupplies { $0.loadInk(prints: 36); $0.loadPaper(sheets: 18) }
        let first = try store.add(record("first", state: .queued), sheet: noisyBitmap(seed: 1))
        let second = try store.add(record("second", state: .queued), sheet: noisyBitmap(seed: 2))
        let printed = try store.add(record("printed", state: .sent, sent: Date()), sheet: noisyBitmap(seed: 3))
        XCTAssertEqual(store.supplies.inkLeft, 35, "a sheet sent counts, a queued one does not")
        XCTAssertEqual(store.queue.map(\.title), ["first", "second"])
        store.move(second.id, by: -1)
        XCTAssertEqual(store.queue.map(\.title), ["second", "first"])
        store.move(second.id, by: -1)
        XCTAssertEqual(store.queue.map(\.title), ["second", "first"], "the first stays first")
        store.markFinished(printed.id, printed: true)

        let reopened = PrintRecordStore(folder: folder)
        XCTAssertNil(reopened.storageWarning)
        XCTAssertEqual(reopened.queue.map(\.title), ["second", "first"])
        XCTAssertEqual(reopened.history.map(\.title), ["printed"])
        XCTAssertEqual(reopened.history.first?.state, .printed)
        XCTAssertEqual(reopened.supplies, store.supplies)
        XCTAssertEqual(try reopened.loadSheet(first.id), noisyBitmap(seed: 1), "the sheet is kept dot for dot")
    }

    func testASheetThatDidNotPrintGivesItsInkAndPaperBack() throws {
        let store = PrintRecordStore(folder: folder)
        store.updateSupplies { $0.loadInk(prints: 36); $0.loadPaper(sheets: 10) }
        let queued = try store.add(record("q", state: .queued), sheet: noisyBitmap())
        store.markSent(queued.id, printer: "Canon SELPHY CP1500", paper: "Postcard")
        XCTAssertEqual(store.supplies.inkLeft, 35)
        XCTAssertEqual(store.supplies.paperLeft, 9)
        XCTAssertEqual(store.record(queued.id)?.paper, "Postcard", "the paper printed on is recorded")
        store.markFinished(queued.id, printed: false, problem: "No paper")
        XCTAssertEqual(store.supplies.inkLeft, 36)
        XCTAssertEqual(store.supplies.paperLeft, 10)
        XCTAssertEqual(store.record(queued.id)?.state, .failed)
        XCTAssertEqual(store.record(queued.id)?.problem, "No paper")
        store.markFinished(queued.id, printed: false)
        XCTAssertEqual(store.supplies.inkLeft, 36, "an ending is recorded once")
    }

    func testPrintingAgainMakesANewLineWithTheSameSheet() throws {
        let store = PrintRecordStore(folder: folder)
        let original = try store.add(record("photo", state: .sent, sent: Date(timeIntervalSinceNow: -60)), sheet: noisyBitmap(seed: 9))
        let again = try store.duplicate(original.id, as: .sent, printer: "Other", paper: "Postcard")
        XCTAssertNotEqual(again.id, original.id)
        XCTAssertEqual(store.history.map(\.id), [again.id, original.id], "newest first")
        XCTAssertEqual(again.printer, "Other")
        XCTAssertEqual(again.intent, original.intent)
        XCTAssertEqual(try store.loadSheet(again.id), try store.loadSheet(original.id))
        let queuedAgain = try store.duplicate(original.id, as: .queued)
        XCTAssertEqual(store.queue.map(\.id), [queuedAgain.id])
        XCTAssertNil(queuedAgain.sent)
        store.remove([original.id])
        XCTAssertNil(store.record(original.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(store.sheetURL(original.id)).path), "its sheet is deleted")
        XCTAssertEqual(try store.loadSheet(again.id), noisyBitmap(seed: 9), "the copies keep theirs")
        store.clearHistory()
        XCTAssertTrue(store.history.isEmpty)
        XCTAssertEqual(store.queue.count, 1, "clearing the history leaves the queue")
    }

    func testASheetToCheckWithTheScannerIsNeverDropped() throws {
        let store = PrintRecordStore(folder: folder, keptSheets: 1, keptRecords: 1)
        var old = record("checked", state: .sent, sent: Date(timeIntervalSince1970: 1))
        old.scanCheck = ScanCheck(areas: [], white: nil, paperWhite: [94, 0, -4])
        try store.add(old, sheet: noisyBitmap())
        for index in 0..<3 { try store.add(record("p\(index)", state: .sent, sent: Date(timeIntervalSince1970: Double(1000 + index))), sheet: noisyBitmap()) }
        XCTAssertEqual(store.history.map(\.title), ["p2", "checked"])
        XCTAssertEqual(store.record(old.id)?.hasSheet, true)
    }

    func testOnlyTheMostRecentSheetsAreKeptAndTheQueueAlways() throws {
        let store = PrintRecordStore(folder: folder, keptSheets: 2, keptRecords: 3)
        let queued = try store.add(record("queued", state: .queued, sent: nil), sheet: noisyBitmap())
        var ids: [PrintRecord.ID] = []
        for index in 0..<5 {
            ids.append(try store.add(record("p\(index)", state: .sent, sent: Date(timeIntervalSince1970: Double(1000 + index))),
                                     sheet: noisyBitmap()).id)
        }
        XCTAssertEqual(store.history.map(\.title), ["p4", "p3", "p2"], "at most 3 lines")
        XCTAssertEqual(store.history.map(\.hasSheet), [true, true, false], "at most 2 sheets")
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(store.sheetURL(ids[2])).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(store.sheetURL(ids[0])).path))
        XCTAssertThrowsError(try store.duplicate(ids[2], as: .sent), "a sheet no longer kept cannot be printed again")
        XCTAssertEqual(store.queue.map(\.id), [queued.id])
        XCTAssertNotNil(try? store.loadSheet(queued.id))
    }

    func testFewerSheetsKeptLetsTheOldestGoAtOnce() throws {
        let store = PrintRecordStore(folder: folder, keptSheets: 4)
        for index in 0..<4 {
            try store.add(record("p\(index)", state: .sent, sent: Date(timeIntervalSince1970: Double(1000 + index))), sheet: noisyBitmap())
        }
        XCTAssertEqual(store.history.map(\.hasSheet), [true, true, true, true])
        store.keptSheets = 2
        XCTAssertEqual(store.history.map(\.hasSheet), [true, true, false, false])
        XCTAssertEqual(PrintRecordStore(folder: folder, keptSheets: 2).history.map(\.hasSheet), [true, true, false, false], "saved")
        store.keptSheets = 10
        XCTAssertEqual(store.history.map(\.hasSheet), [true, true, false, false], "a sheet let go does not come back")
    }

    func testTheDefaultsKeep15SheetsAndTheSettingIsRemembered() throws {
        XCTAssertEqual(PrintRecordStore(folder: folder).keptSheets, 15)
        let suite = "selphy-records-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(settings.keptSheetsForReprint, 15)
        XCTAssertNil(settings.printRecordsFolderBookmark)
        XCTAssertNil(try settings.printRecordsFolder(), "none chosen: the app's own folder")
        settings.keptSheetsForReprint = 40
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try settings.choosePrintRecordsFolder(at: folder)
        let again = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(again.keptSheetsForReprint, 40)
        XCTAssertEqual(try again.printRecordsFolder()?.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
        XCTAssertEqual(PrintRecordStore.folder(in: folder)?.lastPathComponent, PrintRecordStore.chosenSubfolderName)
        again.clearPrintRecordsFolder()
        XCTAssertNil(try again.printRecordsFolder())
    }

    func testMovingToAnotherFolderTakesEverythingAndLeavesNothingBehind() throws {
        let store = PrintRecordStore(folder: folder)
        store.updateSupplies { $0.loadInk(prints: 54) }
        let queued = try store.add(record("q", state: .queued), sheet: noisyBitmap(seed: 1))
        let printed = try store.add(record("p", state: .sent, sent: Date()), sheet: noisyBitmap(seed: 2))
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-records-other-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: other) }
        let target = try XCTUnwrap(PrintRecordStore.folder(in: other))
        // A file of the user's in the old folder is never touched.
        try Data("mine".utf8).write(to: folder.appendingPathComponent("notes.txt"))

        try store.relocate(to: target)
        XCTAssertEqual(store.folder, target)
        XCTAssertEqual(try store.loadSheet(queued.id), noisyBitmap(seed: 1))
        XCTAssertEqual(try store.loadSheet(printed.id), noisyBitmap(seed: 2))
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(left, ["notes.txt"], "only the app's files moved")
        let reopened = PrintRecordStore(folder: target)
        XCTAssertEqual(reopened.records.map(\.id), [queued.id, printed.id])
        XCTAssertEqual(reopened.supplies.inkLeft, 53)

        // Back to the first folder, which in the meantime got a list of its own: both are kept.
        let elsewhere = PrintRecordStore(folder: folder)
        let theirs = try elsewhere.add(record("theirs", state: .queued), sheet: noisyBitmap(seed: 3))
        try store.relocate(to: folder)
        XCTAssertEqual(Set(store.records.map(\.id)), [queued.id, printed.id, theirs.id])
        XCTAssertEqual(try store.loadSheet(theirs.id), noisyBitmap(seed: 3))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathComponent("records.json").path))
    }

    func testAnUnreadableListIsSetAsideNotDeleted() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appendingPathComponent("records.json"))
        let store = PrintRecordStore(folder: folder)
        XCTAssertNotNil(store.storageWarning)
        XCTAssertTrue(store.records.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("records-unreadable-") }, "\(names)")
    }

    func testAQueuedSheetWhoseFileIsGoneIsDropped() throws {
        let store = PrintRecordStore(folder: folder)
        let queued = try store.add(record("gone", state: .queued), sheet: noisyBitmap())
        let printed = try store.add(record("old", state: .sent, sent: Date()), sheet: noisyBitmap())
        try FileManager.default.removeItem(at: try XCTUnwrap(store.sheetURL(queued.id)))
        try FileManager.default.removeItem(at: try XCTUnwrap(store.sheetURL(printed.id)))
        let reopened = PrintRecordStore(folder: folder)
        XCTAssertTrue(reopened.queue.isEmpty)
        XCTAssertEqual(reopened.history.first?.hasSheet, false, "listed, but no longer printable")
    }

    func testTheSettingsAreDescribedInTheLanguageChosenNow() {
        defer { Localizer.shared.language = .english }
        var sheet = record("x", state: .queued)
        sheet.layout = 4
        XCTAssertEqual(sheet.settingsSummary, "Perceptual · BPC yes · 4 photos per sheet")
        sheet.layout = 1
        sheet.fit = PrintFit.fill.rawValue
        XCTAssertTrue(sheet.settingsSummary.hasSuffix(PrintFit.fill.title))
        sheet.fit = PrintFit.fit.rawValue
        sheet.margin = 10
        sheet.marginBelow = 0
        XCTAssertTrue(sheet.settingsSummary.hasSuffix("white margin 10.0 mm"), sheet.settingsSummary)
        sheet.marginBelow = 4.5
        XCTAssertTrue(sheet.settingsSummary.hasSuffix("white margin 10.0 mm, 4.5 mm more below"), sheet.settingsSummary)
        Localizer.shared.language = .italian
        XCTAssertTrue(sheet.settingsSummary.hasPrefix("Percettivo · BPC sì"), sheet.settingsSummary)
    }

    // MARK: Printing the stored sheet

    func testAJobTitleIsAlwaysOneThePrintSystemTakes() {
        func title(_ name: String, others: Int = 0) -> String {
            PrintService.jobTitle(for: [URL(fileURLWithPath: "/p/\(name).png")] + (0..<others).map { URL(fileURLWithPath: "/p/\($0).png") })
        }
        XCTAssertEqual(title("Città d’arte 1_SELPHY"), "Città d’arte 1_SELPHY")
        XCTAssertEqual(title(String(repeating: "a", count: 240)).utf8.count, 240)
        // CUPS refuses a name longer than 255 bytes, or with a line break in it.
        XCTAssertEqual(title(String(repeating: "写", count: 200)), String(repeating: "写", count: 85))
        XCTAssertEqual(title(String(repeating: "写", count: 200), others: 3), String(repeating: "写", count: 84) + " +3")
        XCTAssertEqual(title(String(repeating: "👨‍👩‍👧", count: 40)), String(repeating: "👨‍👩‍👧", count: 14), "no character is cut in half")
        XCTAssertEqual(title("one\ntwo"), "one two")
    }

    func testTheCopyOfAPhotoWithAVeryLongNameHasANameTheDiskTakes() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(ExportService.baseName(forCopyOf: URL(fileURLWithPath: "/p/Mare 1.jpg")), "Mare 1_SELPHY")
        for character in ["a", "è", "写", "👨‍👩‍👧"] {
            let photo = URL(fileURLWithPath: "/p/" + String(repeating: character, count: 250) + ".jpg")
            let name = ExportService.baseName(forCopyOf: photo)
            XCTAssertTrue(name.hasPrefix(character) && name.hasSuffix(character + "_SELPHY"))
            for _ in 0..<3 {
                let copy = ExportService.uniqueURL(in: folder, baseName: name, pathExtension: "jpeg")
                try Data([1]).write(to: copy)
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 12)
    }

    func testAStoredSheetPrintsDotForDotOnThePaperItWasMadeFor() throws {
        let width = PrintRaster.postcardWidth, height = PrintRaster.postcardHeight
        let sheet = noisyBitmap(width: width, height: height, seed: 42)
        let url = folder.appendingPathComponent("sheet.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PrintRecordStore.write(sheet, to: url)
        let read = try XCTUnwrap(PrintRecordStore.read(url))
        XCTAssertEqual(read, sheet, "lossless and never converted")

        let info = PrintService.defaultPrintInfo()
        let paper = CGSize(width: CGFloat(width) / PrintRaster.pixelsPerPoint, height: CGFloat(height) / PrintRaster.pixelsPerPoint)
        info.paperSize = paper
        let operation = try PrintService.makeOperation(stored: read, title: "Again", printInfo: info, showsPanel: false)
        XCTAssertEqual(operation.jobTitle, "Again")
        let view = try XCTUnwrap(operation.view as? PrintImageView)
        XCTAssertTrue(view.prepareRaster(paper: paper, imageable: CGRect(origin: .zero, size: paper)))
        let raster = try XCTUnwrap(view.raster)
        XCTAssertEqual(raster.area, PrintRaster.PixelRect(x: 0, y: 0, width: width, height: height))
        XCTAssertEqual(raster.bitmap, sheet, "the same dots go to the printer again")
    }

    func testSheetsAreMadeForTheQueueAsPrintingWouldMakeThem() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let urls = try (0..<3).map { index -> URL in
            let url = folder.appendingPathComponent("copy\(index).png")
            try PrintRecordStore.write(noisyBitmap(width: 60, height: 40, seed: UInt64(index)), to: url)
            return url
        }
        let service = PrintService()
        let remembered = PrintChoice(printer: "no such printer \(UUID().uuidString)", paper: "")
        let prepared = try await service.prepareSheets([[urls[0], urls[1]], [nil, urls[2]]], fit: .fit, layout: .two, remembered: remembered)
        XCTAssertEqual(prepared.map(\.title), ["copy0 +1", "copy2"])
        XCTAssertEqual(prepared.map(\.files), [[urls[0], urls[1]], [urls[2]]])
        // The same sheet as the print operation makes for the same paper.
        let operation = try PrintService.makeOperation(places: [urls[0], urls[1]], layout: .two, fit: .fit,
                                                       printInfo: PrintService.defaultPrintInfo(), showsPanel: false)
        let view = try XCTUnwrap(operation.view as? PrintImageView)
        let printed = try XCTUnwrap(view.raster)
        if printed.area == prepared[0].area {
            XCTAssertEqual(printed.bitmap, prepared[0].raster)
        }
        XCTAssertEqual(prepared[0].raster.width, prepared[0].area.width)
        XCTAssertEqual(prepared[0].raster.height, prepared[0].area.height)
        do {
            _ = try await service.prepareSheets([[folder.appendingPathComponent("missing.png")]], fit: .fit, layout: .one,
                                                remembered: remembered)
            XCTFail("a missing copy cannot be made into a sheet")
        } catch {}
    }

    // MARK: Robustness (1.2)

    func testAProblemWithTheFolderStaysAfterASaveThatWorks() throws {
        let store = PrintRecordStore(folder: folder)
        store.warn("The chosen folder cannot be reached.")
        try store.add(record("q", state: .queued), sheet: noisyBitmap())
        XCTAssertEqual(store.storageWarning, "The chosen folder cannot be reached.", "a save that works does not hide it")
    }

    /// A second record that this app cannot read (an unknown state, as a newer app might write).
    private func addUnreadableRecord(to index: URL) throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
        var list = try XCTUnwrap(json["records"] as? [[String: Any]])
        var odd = list[0]
        odd["id"] = UUID().uuidString
        odd["state"] = "teleported"
        list.append(odd)
        json["records"] = list
        try JSONSerialization.data(withJSONObject: json).write(to: index)
    }

    private func keptAside(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("records-unreadable-") }
    }

    /// Lists brought together: what could not be read in the other one is kept aside there too.
    func testAnUnreadableRecordOfAnotherFolderIsKeptAside() throws {
        let own = folder.appendingPathComponent("own", isDirectory: true)
        let chosen = folder.appendingPathComponent("chosen", isDirectory: true)
        let theirs = try PrintRecordStore(folder: chosen).add(record("theirs", state: .queued), sheet: noisyBitmap(seed: 1))
        try addUnreadableRecord(to: chosen.appendingPathComponent("records.json"))
        let store = PrintRecordStore(folder: own)
        let mine = try store.add(record("mine", state: .queued), sheet: noisyBitmap(seed: 2))
        try store.relocate(to: chosen)
        XCTAssertEqual(Set(store.records.map(\.id)), [mine.id, theirs.id])
        XCTAssertEqual(try keptAside(in: chosen).count, 1)
        XCTAssertNotNil(store.storageWarning, "the user is told")

        let late = try PrintRecordStore(folder: own).add(record("late", state: .queued), sheet: noisyBitmap(seed: 3))
        try addUnreadableRecord(to: own.appendingPathComponent("records.json"))
        XCTAssertEqual(try store.takeIn(from: own), 1)
        XCTAssertEqual(Set(store.records.map(\.id)), [mine.id, theirs.id, late.id])
        XCTAssertEqual(try keptAside(in: own).count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: own.appendingPathComponent("records.json").path))
        XCTAssertEqual(try store.takeIn(from: own), 0)
    }

    func testAnUnreadableRecordIsLeftOutNotTheWholeList() throws {
        let store = PrintRecordStore(folder: folder)
        let kept = try store.add(record("kept", state: .queued), sheet: noisyBitmap(seed: 4))
        let index = folder.appendingPathComponent("records.json")
        try addUnreadableRecord(to: index)

        let reopened = PrintRecordStore(folder: folder)
        XCTAssertEqual(reopened.records.map(\.id), [kept.id], "the readable record is kept")
        XCTAssertEqual(try reopened.loadSheet(kept.id), noisyBitmap(seed: 4))
        XCTAssertNotNil(reopened.storageWarning)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("records-unreadable-") }, "the old file is kept aside: \(names)")
        // Once: the next launch finds a list it can read.
        XCTAssertNil(PrintRecordStore(folder: folder).storageWarning)
        XCTAssertEqual(try keptAside(in: folder).count, 1)
    }

    func testSheetsKeptInTheAppsFolderComeBackToTheChosenFolder() throws {
        let own = folder.appendingPathComponent("own", isDirectory: true)
        let chosen = folder.appendingPathComponent("chosen", isDirectory: true)
        let there = PrintRecordStore(folder: chosen)
        let before = try there.add(record("before", state: .queued), sheet: noisyBitmap(seed: 1))
        // A launch with the chosen folder unreachable: the app's own folder is used.
        let fallback = PrintRecordStore(folder: own)
        let meanwhile = try fallback.add(record("meanwhile", state: .queued), sheet: noisyBitmap(seed: 2))

        let back = PrintRecordStore(folder: chosen)
        XCTAssertEqual(try back.takeIn(from: own), 1)
        XCTAssertEqual(back.queue.map(\.id), [before.id, meanwhile.id])
        XCTAssertEqual(try back.loadSheet(meanwhile.id), noisyBitmap(seed: 2))
        XCTAssertNotNil(back.storageWarning, "the user is told")
        XCTAssertFalse(FileManager.default.fileExists(atPath: own.appendingPathComponent("records.json").path))
        XCTAssertEqual(PrintRecordStore(folder: chosen).queue.count, 2)
        XCTAssertEqual(try back.takeIn(from: own), 0, "nothing left to take")
    }

    func testASheetStoredInTheBackgroundIsTheSameSheet() async throws {
        let store = PrintRecordStore(folder: folder)
        let entry = try await store.add(record("bg", state: .queued), writing: noisyBitmap(seed: 5))
        XCTAssertEqual(try store.loadSheet(entry.id), noisyBitmap(seed: 5))
        XCTAssertEqual(try store.storedSheet(entry.id), store.sheetURL(entry.id))
        try FileManager.default.removeItem(at: try XCTUnwrap(store.sheetURL(entry.id)))
        XCTAssertThrowsError(try store.storedSheet(entry.id))
    }

    func testEachSheetFollowsItsOwnJobWhenTitlesAreTheSame() {
        let sent = Date(timeIntervalSince1970: 1_000_000)
        let jobs = [PrintQueue.Job(id: 12, state: .pending, title: "IMG_1", created: sent.addingTimeInterval(40)),
                    PrintQueue.Job(id: 11, state: .processing, title: "IMG_1", created: sent.addingTimeInterval(1)),
                    PrintQueue.Job(id: 9, state: .completed, title: "IMG_1", created: sent.addingTimeInterval(-3600)),
                    PrintQueue.Job(id: 10, state: .completed, title: "Other", created: sent)]
        let first = PrintQueue.matchingJob(in: jobs, titled: "IMG_1", sentAt: sent, excluding: [])
        XCTAssertEqual(first?.id, 11, "the oldest job since the sending, not the newest")
        let second = PrintQueue.matchingJob(in: jobs, titled: "IMG_1", sentAt: sent, excluding: [11])
        XCTAssertEqual(second?.id, 12, "a job already followed is not taken twice")
        XCTAssertNil(PrintQueue.matchingJob(in: jobs, titled: "IMG_1", sentAt: sent, excluding: [11, 12]))
        XCTAssertEqual(PrintQueue.matchingJob(in: jobs, titled: "IMG_1", sentAt: sent, excluding: [], newest: true)?.id, 12, "sheets followed from the newest")
    }

    func testASheetOfSeveralPhotosIsTheSameWhenEachIsMadeInTurn() throws {
        let photos = [noisyBitmap(width: 90, height: 60, seed: 1), noisyBitmap(width: 40, height: 70, seed: 2)]
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: 300, height: 450)
        let expected = try PrintRaster.renderSheet(places: [photos[0], nil, photos[1], nil], layout: .four, area: area)
        let images: [CGImage?] = [try PrintRaster.image(from: photos[0]), nil, try PrintRaster.image(from: photos[1]), nil]
        let made = try PrintImageView.makeRaster(places: images, layout: .four, fit: .fit, position: .centre,
                                                 decoration: SheetDecoration(), area: area)
        XCTAssertEqual(made, expected)
    }

    func testAJobFollowedByIdIsLookedForInTheWholeHistoryOnlyOnceFinished() {
        let sent = Date()
        let active = [PrintQueue.Job(id: 7, state: .processing, title: "A", created: sent)]
        var askedAll = 0
        let found = PrintQueue.job(id: 7, active: active, all: { askedAll += 1; return [] })
        XCTAssertEqual(found??.id, 7)
        XCTAssertEqual(askedAll, 0, "while it prints, the short list is enough")
        let done = PrintQueue.job(id: 7, active: [], all: { askedAll += 1; return [PrintQueue.Job(id: 7, state: .completed, title: "A", created: sent)] })
        XCTAssertEqual(done??.state, .completed)
        XCTAssertEqual(askedAll, 1)
        XCTAssertNil(PrintQueue.job(id: 7, active: nil, all: { nil }), "the print system could not be asked")
    }

    func testThumbnailsAreCountedByTheirMemory() throws {
        let image = try PrintRaster.image(from: noisyBitmap(width: 40, height: 30))
        XCTAssertEqual(ThumbnailCache.cost(of: image), image.bytesPerRow * 30)
        XCTAssertGreaterThanOrEqual(ThumbnailCache.cost(of: image), 40 * 30 * 4)
    }

    // MARK: What the printer reports

    func testThePrintersSuppliesAreReadFromItsMarkers() {
        let markers = PrintQueue.markers(names: "Ink Cassette, Paper", levels: "40,-3")
        XCTAssertEqual(markers, [PrintQueue.Marker(name: "Ink Cassette", level: 40, someLeft: false),
                                 PrintQueue.Marker(name: "Paper", level: nil, someLeft: true)])
        XCTAssertEqual(PrintQueue.markers(names: "", levels: ""), [])
        XCTAssertEqual(PrintQueue.markers(names: "Ribbon", levels: "-2"), [PrintQueue.Marker(name: "Ribbon", level: nil, someLeft: false)])
        XCTAssertEqual(PrintQueue.markers(names: "Ribbon", levels: ""), [PrintQueue.Marker(name: "Ribbon", level: nil, someLeft: false)])
    }

    func testEveryCopyOfASheetTakesItsPaperAndInk() throws {
        let store = PrintRecordStore(folder: folder)
        store.updateSupplies { $0.loadInk(prints: 36); $0.loadPaper(sheets: 18) }
        let queued = try store.add(record("q", state: .queued), sheet: noisyBitmap())
        store.markSent(queued.id, printer: "Canon SELPHY CP1500", paper: "Postcard", copies: 3)
        XCTAssertEqual(store.supplies.inkLeft, 33)
        XCTAssertEqual(PrintRecordStore(folder: folder).record(queued.id)?.copies, 3)
        let again = try store.duplicate(queued.id, as: .sent, copies: 2)
        XCTAssertEqual(store.supplies.paperLeft, 13)
        XCTAssertNil(try store.duplicate(queued.id, as: .queued).copies, "the copies are chosen when it prints")
        store.markFinished(again.id, printed: false)
        XCTAssertEqual(store.supplies.paperLeft, 15, "given back as counted")
        XCTAssertEqual(PrintService.copies(in: PrintService.defaultPrintInfo()), 1)
    }

    /// The same folder reached through a link: nothing is moved, so nothing may be deleted.
    func testMovingToTheSameFolderByAnotherPathKeepsTheSheets() throws {
        let store = PrintRecordStore(folder: folder)
        let queued = try store.add(record("q", state: .queued), sheet: noisyBitmap(seed: 5))
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-records-link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        defer { try? FileManager.default.removeItem(at: link) }
        try store.relocate(to: link)
        XCTAssertEqual(try store.loadSheet(queued.id), noisyBitmap(seed: 5))
        XCTAssertEqual(try store.takeIn(from: link), 0)
        XCTAssertEqual(PrintRecordStore(folder: folder).queue.map(\.id), [queued.id])
    }

    func testAListThatCannotBeReadNowIsNotWrittenOver() throws {
        let queued = try PrintRecordStore(folder: folder).add(record("q", state: .queued), sheet: noisyBitmap())
        let index = folder.appendingPathComponent("records.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: index.path)
        let blind = PrintRecordStore(folder: folder)
        XCTAssertTrue(blind.records.isEmpty)
        blind.updateSupplies { $0.loadInk(prints: 36) }
        XCTAssertNotNil(blind.storageWarning)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: index.path)
        XCTAssertEqual(PrintRecordStore(folder: folder).queue.map(\.id), [queued.id], "the list is still there")
    }
}
