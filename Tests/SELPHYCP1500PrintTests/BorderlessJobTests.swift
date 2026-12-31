import AppKit
import XCTest
@testable import SELPHYCP1500Print

/// What reaches the printer. The CI sets up a queue with the SELPHY's own PPD and a stand-in for the
/// printer at its other end (scripts/fake-selphy.py), which keeps every request and document: here the
/// borderless sheets are printed as the app prints them, through macOS's print system, and what arrives
/// is compared with the job the owner printed and measured on paper (2026-12-25, dot for dot).
@MainActor
final class BorderlessJobTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var printer = ""
    private var received = URL(fileURLWithPath: "/")
    private let borderless = BorderlessRaster.postcard

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTED"] else {
            throw XCTSkip("no stand-in for the SELPHY (the CI sets it up)")
        }
        let name = try XCTUnwrap(NSPrinter.printerNames.first(where: PrinterSetup.isSELPHY), "the CI should have set up a SELPHY print queue")
        printer = name
        received = URL(fileURLWithPath: path, isDirectory: true)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-job-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if folder.path != "/" { try? FileManager.default.removeItem(at: folder) }
    }

    /// The job tried on paper: the attributes that say what the printer does with the picture.
    private static let triedOnPaper: NSDictionary = [
        "media-size": ["x-dimension": 10000, "y-dimension": 14800],
        "media-top-margin": 0, "media-bottom-margin": 0, "media-left-margin": 0, "media-right-margin": 0,
        "media-type": "photographic"
    ]

    /// A photo of noise, with a name of its own (the job's title).
    private func photo(width: Int, height: Int, seed: UInt64) throws -> URL {
        var random = SeededRandom(seed)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in pixels.indices where i % 4 != 3 { pixels[i] = UInt8(truncatingIfNeeded: random.next()) }
        let url = folder.appendingPathComponent("\(UUID().uuidString).png")
        try PrintRecordStore.write(PrintRaster.Bitmap(width: width, height: height, pixels: pixels), to: url)
        return url
    }

    /// The request and the document the printer received for the job titled `title`.
    private func arrived(_ title: String) async throws -> (request: [String: Any], document: Data) {
        for _ in 0..<240 {
            for file in (try? FileManager.default.contentsOfDirectory(at: received, includingPropertiesForKeys: nil)) ?? []
            where file.pathExtension == "json" {
                guard let request = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
                      let job = request["job"] as? [String: Any], let operation = job["operation"] as? [String: Any],
                      operation["job-name"] as? String == title else { continue }
                return (request, try Data(contentsOf: file.deletingPathExtension().appendingPathExtension("bin")))
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw XCTestError(.timeoutWhileWaiting)
    }

    /// A printer that answers once, then never again.
    private final class OneAnswer: Sendable {
        private let answers = Guarded(true)
        func next() -> Bool { answers.withLock { value in defer { value = false }; return value } }
    }

    private func assertAsTriedOnPaper(_ sheet: PrintService.SentSheet, copies: Int = 1, _ what: String,
                                      file: StaticString = #filePath, line: UInt = #line) async throws {
        let raster = try XCTUnwrap(sheet.raster, file: file, line: line)
        XCTAssertTrue(borderless.isRaster(raster), what, file: file, line: line)
        XCTAssertEqual(sheet.area, borderless.area, what, file: file, line: line)
        XCTAssertNotNil(sheet.job, what, file: file, line: line)
        let (request, document) = try await arrived(sheet.title)
        // The document is the app's own JPEG, byte for byte: nothing on the way made it again.
        XCTAssertEqual(document, try PrintRaster.jpeg(from: raster), what, file: file, line: line)
        XCTAssertEqual(JPEGFormat(document), .triedOnPaper, what, file: file, line: line)
        let job = try XCTUnwrap((request["job"] as? [String: Any])?["job"] as? [String: Any], file: file, line: line)
        XCTAssertEqual(job["media-col"] as? NSDictionary, Self.triedOnPaper, what, file: file, line: line)
        XCTAssertEqual(job["copies"] as? Int ?? 1, copies, what, file: file, line: line)
        XCTAssertTrue(["color", nil].contains(job["print-color-mode"] as? String), what, file: file, line: line)
        // Not passed on by the queue: the printer's own choice, which covers a paper without margins.
        XCTAssertTrue(["fill", nil].contains(job["print-scaling"] as? String), what, file: file, line: line)
        let documentAttributes = (request["document"] as? [String: Any])?["operation"] as? [String: Any]
        XCTAssertEqual(documentAttributes?["document-format"] as? String, "image/jpeg", what, file: file, line: line)
        diagnostic("Format check (\(what)): \(job)")
    }

    private var remembered: PrintChoice { PrintChoice(printer: printer, paper: "") }

    func testEveryKindOfBorderlessSheetArrivesAsTheOneTriedOnPaper() async throws {
        let service = PrintService()
        let photos = try (0..<4).map { try photo(width: 600, height: 400 + 10 * $0, seed: UInt64($0)) }
        let whole = try photo(width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight, seed: 9)
        var sheets: [(String, PrintService.Outcome)] = []
        sheets.append(("one photo, fitted", await service.print(files: [whole], fit: .fit, remembered: remembered, showsPanel: false, in: nil)))
        sheets.append(("one photo, filled", await service.print(files: [photos[0]], fit: .fill, remembered: remembered, showsPanel: false, in: nil)))
        for layout in [SheetLayout.two, .four] {
            // The first photo gives the sheet its title: a different one each time.
            let places = Array(photos[(layout == .two ? 1 : 0)...].prefix(layout.rawValue))
            sheets.append(("\(layout.rawValue) photos", await service.print(files: places, fit: .fit, layout: layout, remembered: remembered,
                                                                         showsPanel: false, in: nil)))
        }
        sheets.append(("a frame", await service.print(sheets: [[photos[2]]], fit: .fit, layout: .one, remembered: remembered, showsPanel: false,
                                                     decorations: [SheetDecoration(style: .polaroid)], in: nil)))
        for (what, outcome) in sheets {
            guard case .sent(let sent) = outcome, let sheet = sent.first else { XCTFail("\(what): \(outcome)"); continue }
            try await assertAsTriedOnPaper(sheet, what)
        }
        // On the paper, dot for dot, the photo itself.
        let first = try XCTUnwrap(sheets[0].1.sent.first?.raster), source = try XCTUnwrap(PrintRecordStore.read(whole))
        XCTAssertTrue(borderless.onPaper(first) == source)
    }

    /// Sheets with a different number of photos in one print (2.2): each as if it were printed with others of its kind.
    func testSheetsWithTheirOwnNumberOfPhotosInOnePrint() async throws {
        let photos = try (0..<4).map { try photo(width: 600, height: 400 + 10 * $0, seed: UInt64(40 + $0)) }
        let sheets: [[URL?]] = [[photos[0]], [nil], [photos[1], photos[2]], [photos[3], nil, photos[0], nil]]
        let outcome = await PrintService().print(sheets: sheets, layouts: [.one, .one, .two, .four], fit: .fill, remembered: remembered, showsPanel: false, in: nil)
        guard case .sent(let sent) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(sent.count, 3, "an empty sheet is not printed")
        for (sheet, (places, layout)) in zip(sent, [(sheets[0], SheetLayout.one), (sheets[2], .two), (sheets[3], .four)]) {
            try await assertAsTriedOnPaper(sheet, "\(layout.rawValue) photos")
            let alone = await PrintService().print(sheets: [places], fit: .fill, layout: layout, remembered: remembered, showsPanel: false, in: nil)
            XCTAssertTrue(alone.sent.first?.raster == sheet.raster, "\(layout.rawValue) photos")
        }
    }

    /// With an A4 remembered for the SELPHY (issue #3) the sheet still goes out for the borderless Postcard.
    func testALargePaperRememberedDoesNotReachThePrinter() async throws {
        let photo = try photo(width: 600, height: 800, seed: 21)
        let outcome = await PrintService().print(files: [photo], fit: .fill, remembered: PrintChoice(printer: printer, paper: "iso-a4"),
                                                 showsPanel: false, in: nil)
        guard case .sent(let sent) = outcome, let sheet = sent.first else { return XCTFail("\(outcome)") }
        XCTAssertEqual(sheet.paper, PrinterSetup.borderlessPostcard)
        try await assertAsTriedOnPaper(sheet, "A4 remembered")
    }

    /// The print queue and *Print again*, also of a sheet kept by a version up to 2.0.1.
    func testSheetsPrintedAgainArriveTheSameWay() async throws {
        let service = PrintService()
        let target = service.sheetTarget(remembered: remembered)
        XCTAssertEqual(target.area, borderless.area)
        let photo = try photo(width: 500, height: 700, seed: 3)
        let queued = try await PrintService.prepareSheet([photo], fit: .fill, layout: .one, position: .centre, decoration: SheetDecoration(), target: target)
        let made = try XCTUnwrap(queued)
        let new = folder.appendingPathComponent("new.png"), old = folder.appendingPathComponent("old.png")
        try PrintRecordStore.write(made.raster, to: new)
        try PrintRecordStore.write(PrintRaster.Bitmap(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight), to: old)
        let titles = [UUID().uuidString, UUID().uuidString]
        let outcome = await service.print(stored: [.init(file: new, title: titles[0]), .init(file: old, title: titles[1])],
                                          remembered: remembered, showsPanel: false, in: nil)
        guard case .sent(let sent) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(sent.map(\.title), titles)
        XCTAssertTrue(sent[0].raster == made.raster, "the same dots")
        try await assertAsTriedOnPaper(sent[0], "from the queue")
        try await assertAsTriedOnPaper(sent[1], "kept by an earlier version")
        let followed = await PrintMonitor.follow(sent[0], every: .milliseconds(300)) { _ in }
        XCTAssertEqual(followed, .completed, "followed by the id of its job")
    }

    /// macOS calls "completed" also what was cancelled or stopped on the printer: the printer is asked.
    func testASheetCancelledOnThePrinterIsNotCalledPrinted() async throws {
        let sheet = folder.appendingPathComponent("sheet.png")
        try PrintRecordStore.write(PrintRaster.Bitmap(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight), to: sheet)
        let id = UUID().uuidString
        let endings: [(String, PrintMonitor.Progress)] = [
            ("printed \(id)", .completed), ("cancelled \(id)", .failed(tr("The job was cancelled on the printer."))),
            ("stopped \(id)", .failed(tr("The printer stopped the job."))), ("forgotten \(id)", .completed),
        ]
        var told: [Int] = []
        let outcome = await PrintService().print(stored: endings.map { .init(file: sheet, title: $0.0) }, remembered: remembered, showsPanel: false,
                                                 onSent: { index, _ in told.append(index) }, in: nil)
        guard case .sent(let sent) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(told, [0, 1, 2, 3], "each sheet as soon as it is handed over")
        for (sheet, (title, ending)) in zip(sent, endings) {
            let followed = await PrintMonitor.follow(sheet, every: .milliseconds(300)) { _ in }
            XCTAssertEqual(followed, ending, title)
        }
        // One that stops answering before the end: nobody can say.
        let last = await PrintService().print(stored: [.init(file: sheet, title: "forgotten again \(id)")], remembered: remembered, showsPanel: false, in: nil)
        let lost = try XCTUnwrap(last.printed.first)
        let answers = OneAnswer()
        let witness = PrinterWitness(state: { answers.next() ? CPNP.Status() : nil }, finished: { _, _, _ in nil })
        // Its answer comes before the job is looked at.
        let result = await PrintMonitor.follow(lost, every: .milliseconds(300), asking: .seconds(60), patience: .seconds(1), witness: witness) { _ in }
        XCTAssertEqual(result, .unconfirmed)
        // Only the last question lost, but the printer says the sheet is printed: its word counts.
        let other = await PrintService().print(stored: [.init(file: sheet, title: "one lost \(id)")], remembered: remembered, showsPanel: false, in: nil)
        let whole = try XCTUnwrap(other.printed.first)
        let once = OneAnswer()
        let sure = PrinterWitness(state: { once.next() ? CPNP.Status() : nil }, finished: { _, _, _ in PrinterWitness.Finished(job: 1_000_000, ending: .printed) })
        let printed = await PrintMonitor.follow(whole, every: .milliseconds(300), asking: .seconds(60), witness: sure) { _ in }
        XCTAssertEqual(printed, .completed)
    }

    /// Two sheets with the same title left printing, the second cancelled on the printer: each gets its own ending.
    func testSheetsWithTheSameTitleKeepTheirOwnEndingAtTheNextLaunch() async throws {
        let sheet = folder.appendingPathComponent("sheet.png")
        try PrintRecordStore.write(PrintRaster.Bitmap(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight), to: sheet)
        let title = "first only \(UUID().uuidString)"
        let outcome = await PrintService().print(stored: [.init(file: sheet, title: title), .init(file: sheet, title: title)],
                                                 remembered: remembered, showsPanel: false, in: nil)
        XCTAssertEqual(outcome.printed.count, 2)
        let store = PrintRecordStore(folder: folder.appendingPathComponent("records", isDirectory: true))
        var ids: [PrintRecord.ID] = []
        for sent in outcome.printed {
            let record = PrintRecord(title: title, photos: [], intent: "perceptual", blackPointCompensation: true, profile: "", layout: 1, fit: "fit",
                                     printer: sent.printer, paper: sent.paper, area: borderless.area, created: sent.sentAt, state: .sent,
                                     sent: sent.sentAt, job: nil)
            ids.append(try store.add(record, sheet: PrintRaster.Bitmap(white: 10, 10)).id)
        }
        for task in PrintQueueModel(store: store).resumeFollowing(every: .milliseconds(300)) { await task.value }
        XCTAssertEqual(ids.map { store.record($0)?.state }, [.printed, .failed])
    }

    /// Whoever is told of each sheet gets its dots, before the next one is made; the outcome does not keep them all.
    func testASheetIsToldWithItsDotsBeforeTheNextOne() async throws {
        let photos = try (0..<2).map { try photo(width: 500, height: 700, seed: UInt64(40 + $0)) }
        let service = PrintService()
        let target = service.sheetTarget(remembered: remembered)
        var expected: [PrintRaster.Bitmap] = []
        for photo in photos {
            let made = try await PrintService.prepareSheet([photo], fit: .fill, layout: .one, position: .centre, decoration: SheetDecoration(), target: target)
            expected.append(try XCTUnwrap(made).raster)
        }
        var told: [PrintRaster.Bitmap?] = []
        var overlapping = false, isBusy = false
        let outcome = await service.print(sheets: photos.map { [$0] }, fit: .fill, layout: .one, remembered: remembered, showsPanel: false,
                                          onSent: { index, sheet in
                                              overlapping = overlapping || isBusy || index != told.count
                                              isBusy = true
                                              told.append(sheet.raster)
                                              try? await Task.sleep(for: .milliseconds(50))
                                              isBusy = false
                                          }, in: nil)
        XCTAssertFalse(overlapping)
        XCTAssertTrue(told.compactMap { $0 } == expected, "the same dots as made on their own")
        XCTAssertEqual(outcome.printed.map { $0.raster == nil }, [true, true])
    }

    /// The app closed while a sheet prints: at the next launch its end is found, by the number of its job or by its title.
    func testASheetLeftPrintingIsFollowedAtTheNextLaunch() async throws {
        let sheet = folder.appendingPathComponent("sheet.png"), white = PrintRaster.Bitmap(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight)
        try PrintRecordStore.write(white, to: sheet)
        let titles = ["printed", "cancelled", "printed without number"].map { "\($0) \(UUID().uuidString)" }
        let outcome = await PrintService().print(stored: titles.map { .init(file: sheet, title: $0) }, remembered: remembered, showsPanel: false, in: nil)
        let records = folder.appendingPathComponent("records", isDirectory: true)
        let store = PrintRecordStore(folder: records)
        store.loadPaper(sheets: 10)
        for (index, sent) in outcome.printed.enumerated() {
            try store.add(PrintRecord(title: sent.title, photos: [], intent: "perceptual", blackPointCompensation: true, profile: "", layout: 1, fit: "fit",
                                      printer: sent.printer, paper: sent.paper, area: borderless.area, created: sent.sentAt, state: .sent,
                                      sent: sent.sentAt, job: index == 2 ? nil : sent.job), sheet: PrintRaster.Bitmap(white: 10, 10))
        }
        XCTAssertEqual(store.supplies.paperLeft, 7)
        let reopened = PrintRecordStore(folder: records)
        let model = PrintQueueModel(store: reopened)
        for task in model.resumeFollowing(every: .milliseconds(300)) { await task.value }
        XCTAssertEqual(titles.map { title in reopened.records.first { $0.title == title }?.state }, [.printed, .failed, .printed])
        XCTAssertNotNil(reopened.records.last?.job, "found, and kept")
        XCTAssertEqual(reopened.supplies.paperLeft, 8)
        XCTAssertTrue(model.resumeFollowing().isEmpty, "once")
    }

    func testTheCopiesChosenAreAskedOfThePrinter() async throws {
        let info = PrintService.defaultPrintInfo()
        PrinterSetup.apply(remembered, to: info)
        XCTAssertEqual(PMSetCopies(OpaquePointer(info.pmPrintSettings()), 3, false), noErr)
        info.updateFromPMPrintSettings()
        let title = UUID().uuidString
        _ = try await BorderlessJob.send(borderless.withBleed(PrintRaster.Bitmap(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight)),
                                         title: title, info: info)
        let (request, _) = try await arrived(title)
        XCTAssertEqual(((request["job"] as? [String: Any])?["job"] as? [String: Any])?["copies"] as? Int, 3)
    }

    /// Black and white chosen in the print dialog is asked of the printer; colour otherwise.
    func testBlackAndWhiteIsAskedOfThePrinter() async throws {
        let info = PrintService.defaultPrintInfo()
        PrinterSetup.apply(remembered, to: info)
        XCTAssertFalse(PrintService.isGrayscale(info))
        XCTAssertEqual(PMPrintSettingsSetValue(OpaquePointer(info.pmPrintSettings()), "ColorModel" as CFString, "Gray" as CFString, false), noErr)
        info.updateFromPMPrintSettings()
        XCTAssertTrue(PrintService.isGrayscale(info))
        let title = UUID().uuidString
        _ = try await BorderlessJob.send(borderless.withBleed(PrintRaster.Bitmap(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight)),
                                         title: title, info: info)
        let (request, document) = try await arrived(title)
        let job = (request["job"] as? [String: Any])?["job"] as? [String: Any]
        // macOS asks for "auto-monochrome" where the printer offers it.
        XCTAssertTrue(["monochrome", "auto-monochrome"].contains(job?["print-color-mode"] as? String), "\(job ?? [:])")
        XCTAssertEqual(JPEGFormat(document), .triedOnPaper)
    }

    /// A queue that is not there: an error with a reason, and nothing sent another way.
    func testAMissingQueueIsAnError() {
        XCTAssertThrowsError(try PrintQueue.send(jpeg: Data([0xFF, 0xD8]), title: "a", to: "no such printer", paper: "Postcard.Fullbleed", copies: 1)) {
            guard case PrintService.PrintError.noQueue("no such printer") = $0 else { return XCTFail("\($0)") }
        }
    }
}
