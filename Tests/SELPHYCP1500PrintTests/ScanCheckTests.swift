import CoreGraphics
import ImageIO
import PDFKit
import XCTest
@testable import SELPHYCP1500Print

/// A printed photo checked with the scanner. The "scan" is the sheet itself, turned and laid on a larger
/// glass, read with the printer's profile as if it were the scanner's: what is measured must then be what
/// the profile predicted.
@MainActor
final class ScanCheckTests: XCTestCase {
    private func printerProfile() throws -> Data { try Data(contentsOf: profileURL()) }

    private func profileURL() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"], FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("Set SELPHY_TEST_PRINTER_PROFILE to run the scanner check with the printer profile.")
        }
        return URL(fileURLWithPath: path)
    }

    private func picture(_ role: PhotoRole) throws -> CGImage {
        let url = try XCTUnwrap(BuiltInTestPhotos.url(for: role))
        return try XCTUnwrap(Thumbnail.make(url: url, maxPixel: 1800))
    }

    /// One photo with a white margin on the borderless Postcard, as the printer receives it.
    private func raster(_ role: PhotoRole, borderless: Bool = true) throws -> PrintRaster.Bitmap {
        var decoration = SheetDecoration()
        decoration.spacing.margin = PhotoMargin(millimetres: 10, extraBelow: 0)
        return try PrintImageView.makeRaster(places: [try picture(role)], layout: .one, fit: .fit, position: .centre, decoration: decoration,
                                             area: SheetPaper.borderless.area, borderless: borderless ? .postcard : nil)
    }

    /// The sheet on the glass, turned a quarter turn, on a grey lid.
    private func glass(_ sheet: PrintRaster.Bitmap, x: Int = 130, y: Int = 210) -> PrintRaster.Bitmap {
        var scan = PrintRaster.Bitmap(width: 2100, height: 1500, pixels: [UInt8](repeating: 225, count: 2100 * 1500 * 4))
        scan.paste(PrintRaster.turned(sheet), x: x, y: y)
        return scan
    }

    private func scan(_ bitmap: PrintRaster.Bitmap) -> ScanImage {
        var rgb = [UInt16](repeating: 0, count: bitmap.width * bitmap.height * 3)
        for i in 0..<bitmap.width * bitmap.height { for c in 0..<3 { rgb[i * 3 + c] = UInt16(bitmap.pixels[i * 4 + c]) * 257 } }
        return ScanImage(width: bitmap.width, height: bitmap.height, rgb16: rgb, embeddedICC: nil, profileName: nil)
    }

    private func record(_ title: String, area: PrintRaster.PixelRect, sent: Date = Date()) -> PrintRecord {
        PrintRecord(title: title, photos: ["\(title).jpg"], intent: RenderingIntent.perceptual.rawValue, blackPointCompensation: true, profile: "",
                    layout: 1, fit: PrintFit.fit.rawValue, printer: "Canon SELPHY CP1500", paper: PrinterSetup.borderlessPostcard, area: area,
                    created: sent, state: .sent, sent: sent)
    }

    private func makeStore(keptSheets: Int = 15) -> PrintRecordStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-scancheck-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return PrintRecordStore(folder: folder, keptSheets: keptSheets)
    }

    /// Three areas, the last one very dark.
    private func smallCheck() -> ScanCheck {
        ScanCheck(areas: [.init(x: 100, y: 100, size: 59, expected: [60, 10, 10]), .init(x: 300, y: 100, size: 59, expected: [80, 0, 0]),
                          .init(x: 100, y: 400, size: 59, expected: [15, 0, 0])], white: nil, paperWhite: [94, 0, -4])
    }

    private func measurement(_ printed: [[Double]], at date: Date = Date()) -> ScanCheck.Measurement {
        .init(date: date, scan: "scan.tif", profile: "scan.icc", printed: printed, whiteMeasured: true, resolution: 300)
    }

    // MARK: Areas and scan

    func testThePrintIsFoundInTheScanAndMeasured() throws {
        let profile = try printerProfile()
        let sent = try raster(.portraitLeaves)
        let sheet = ScanCheckAnalysis.onPaper(sent, area: BorderlessRaster.postcard.area)
        XCTAssertEqual([sheet.width, sheet.height], [1181, 1748], "the paper, without the bleed")
        let check = try ScanCheckAnalysis.prepare(sheet, original: sheet, printerICC: profile)
        XCTAssertGreaterThanOrEqual(check.areas.count, ScanCheck.few)
        XCTAssertNotNil(check.white, "the margin is bare paper")
        XCTAssertTrue(check.areas.allSatisfy { $0.original != nil })
        XCTAssertLessThanOrEqual(check.areas.filter(\.isDark).count, 2)
        for area in check.areas {
            XCTAssertTrue(area.x >= ScanCheck.edge && area.y >= ScanCheck.edge && area.x + area.size <= 1181 - ScanCheck.edge
                          && area.y + area.size <= 1748 - ScanCheck.edge, "away from the edges of the paper")
        }

        let image = scan(glass(sheet))
        let alignment = try ScanCheckAnalysis.align(sheet, in: image)
        XCTAssertGreaterThan(alignment.match, 0.98)
        let measured = try ScanCheckAnalysis.measure(check, in: image, at: alignment, scannerICC: profile, profileName: "p", scanName: "s", byHand: false)
        XCTAssertTrue(measured.whiteMeasured)
        XCTAssertEqual(measured.resolution, 300, accuracy: 2)
        let differences = check.differences(measured)
        XCTAssertLessThan(check.mean(differences), 1.5, "\(differences)")
        XCTAssertEqual(ScanVerdict(mean: check.mean(differences)), .close)
    }

    func testAnotherPrintIsRefusedAndTheCornersCanBeMarked() throws {
        let profile = try printerProfile()
        let area = SheetPaper.borderless.area
        let sheet = ScanCheckAnalysis.onPaper(try raster(.landscape, borderless: false), area: area)
        let other = ScanCheckAnalysis.onPaper(try raster(.market, borderless: false), area: area)
        let image = scan(glass(sheet))
        XCTAssertThrowsError(try ScanCheckAnalysis.align(other, in: image)) { XCTAssertEqual($0 as? ScanCheckAnalysis.Problem, .notFound) }
        // The sheet lies turned: its top left corner is at the bottom left of the glass.
        let left = 130.0, top = 210.0, right = 130.0 + 1748, bottom = 210.0 + 1181
        let corners = [CGPoint(x: left + 6, y: bottom - 4), CGPoint(x: left + 3, y: top + 5), CGPoint(x: right - 5, y: top), CGPoint(x: right, y: bottom - 7)]
        let marked = try ScanCheckAnalysis.align(sheet, in: image, corners: corners)
        XCTAssertGreaterThan(marked.match, 0.98)
        XCTAssertThrowsError(try ScanCheckAnalysis.align(other, in: image, corners: corners)) {
            XCTAssertEqual($0 as? ScanCheckAnalysis.Problem, .notFoundByHand)
        }
        XCTAssertThrowsError(try ScanCheckAnalysis.align(sheet, in: image, corners: corners.reversed())) {
            XCTAssertEqual($0 as? ScanCheckAnalysis.Problem, .notFoundByHand, "in the wrong order")
        }
        // Without a scanner profile, chosen or embedded, there is nothing to read the colours with.
        let check = try ScanCheckAnalysis.prepare(sheet, printerICC: profile)
        XCTAssertNil(check.areas.first?.original)
        XCTAssertThrowsError(try ScanCheckAnalysis.measure(check, in: image, at: marked, scannerICC: nil, profileName: "", scanName: "s", byHand: true))
    }

    func testTheSheetIsLaidOnItsPaper() {
        let sent = SheetPaper.sentWithBorder
        let raster = PrintRaster.Bitmap(width: sent.width, height: sent.height, pixels: [UInt8](repeating: 10, count: sent.width * sent.height * 4))
        let paper = ScanCheckAnalysis.onPaper(raster, area: sent)
        XCTAssertEqual([paper.width, paper.height], [1180, 1748])
        XCTAssertEqual(paper.pixels[(51 * paper.width + 34) * 4], 10)
        XCTAssertEqual(paper.pixels[(51 * paper.width + 33) * 4], 255)
        XCTAssertEqual(paper.pixels[(50 * paper.width + 34) * 4], 255)
    }

    func testThePaperWhiteOfThePrinterProfile() throws {
        let expected = LabMath.xyzToLab([0.8462, 0.8727, 0.7507])
        let white = ScanCheckAnalysis.paperWhite(of: try printerProfile())
        for (a, b) in zip(white, expected) { XCTAssertEqual(a, b, accuracy: 0.05) }
        XCTAssertEqual(ScanCheckAnalysis.paperWhite(of: Data([1, 2, 3])), [100, 0, 0])
    }

    // MARK: What the figures say

    func testDarkTonesStayOutOfTheMeanAndSmallChangesAreNotReported() {
        let check = smallCheck()
        let first = measurement([[60, 10, 10], [80, 0, 0], [30, 0, 0]])
        XCTAssertGreaterThan(check.differences(first)[2], 5)
        XCTAssertEqual(check.mean(check.differences(first)), 0, accuracy: 0.001)
        XCTAssertTrue(check.areas[2].isDark)

        XCTAssertFalse(check.change(from: first, to: measurement([[60.5, 10, 10], [80, 0.5, 0], [15, 0, 0]])).isNoticeable)
        let changed = check.change(from: first, to: measurement([[66, 10, 10], [80, 0, 0], [30, 0, 0]]))
        XCTAssertTrue(changed.isNoticeable)
        XCTAssertEqual(changed.largest, changed.differences[0])

        var area = check.areas[0]
        XCTAssertNil(area.beyondThePrinter)
        area.original = [60, 11, 10]
        XCTAssertNil(area.beyondThePrinter)
        area.original = [60, 60, 10]
        XCTAssertGreaterThan(try XCTUnwrap(area.beyondThePrinter), 10)

        XCTAssertEqual(ScanVerdict(mean: 2.9), .close)
        XCTAssertEqual(ScanVerdict(mean: 5), .withinTheScanner)
        XCTAssertEqual(ScanVerdict(mean: 6), .far)
        XCTAssertNil(ScanCheckModel.suitability(12))
        XCTAssertNotNil(ScanCheckModel.suitability(9))
        XCTAssertNotNil(ScanCheckModel.suitability(0))
    }

    /// The photo's colour is read where the expected one is: in the inner 60% of the area.
    func testThePhotoIsReadInTheMiddleOfAnArea() {
        var sheet = PrintRaster.Bitmap(white: 80, 80)
        for y in 22..<58 { for x in 22..<58 { for c in 0..<3 { sheet.pixels[(y * 80 + x) * 4 + c] = 100 } } }
        XCTAssertEqual(ScanCheckAnalysis.mean(of: sheet, in: .init(x: 10, y: 10, size: 59, expected: [50, 0, 0])), [25700, 25700, 25700])
    }

    // MARK: Kept with the sheet

    func testASheetThatDidNotPrintIsNotProposed() throws {
        let store = makeStore(), white = PrintRaster.Bitmap(white: 30, 44)
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: 30, height: 44)
        var printed = record("printed", area: area, sent: Date(timeIntervalSinceNow: -3600)), failed = record("failed", area: area)
        printed.scanCheck = smallCheck()
        failed.scanCheck = smallCheck()
        try store.add(printed, sheet: white)
        try store.add(failed, sheet: white)
        let model = ScanCheckModel(store: store)
        XCTAssertEqual(model.current?.id, failed.id)
        store.markFinished(failed.id, printed: false, problem: "ink")
        XCTAssertEqual(model.sheets.map(\.id), [printed.id])
        store.addScanMeasurement(measurement([[60, 10, 10], [80, 0, 0], [15, 0, 0]]), to: failed.id)
        XCTAssertEqual(model.sheets.count, 2, "measured: it did come out")
    }

    func testAnotherPaperAndBlackAndWhiteChangeWhatCanBeMeasured() throws {
        let store = makeStore(), sent = SheetPaper.sentWithBorder, sheet = PrintRaster.Bitmap(white: 30, 44)
        func add(whiteAt x: Int, _ y: Int, area: PrintRaster.PixelRect) throws -> PrintRecord.ID {
            var entry = record("sheet", area: area)
            entry.scanCheck = smallCheck()
            entry.scanCheck?.white = .init(x: x, y: y, size: 30, expected: [100, 0, 0])
            return try store.add(entry, sheet: sheet).id
        }
        let around = try add(whiteAt: 500, 20, area: sent), inside = try add(whiteAt: 500, 60, area: sent)
        let borderless = try add(whiteAt: 500, 20, area: BorderlessRaster.postcard.area)
        store.adaptScanCheck(of: around, refitted: false, isGrayscale: false)
        XCTAssertNotNil(store.record(around)?.scanCheck?.white, "on its own paper nothing changes")
        for id in [around, inside, borderless] { store.adaptScanCheck(of: id, refitted: true, isGrayscale: false) }
        XCTAssertNil(store.record(around)?.scanCheck?.white, "the border the printer left is not on the other paper")
        XCTAssertNotNil(store.record(inside)?.scanCheck?.white)
        XCTAssertNotNil(store.record(borderless)?.scanCheck?.white)
        store.adaptScanCheck(of: inside, refitted: false, isGrayscale: true)
        XCTAssertNil(store.record(inside)?.scanCheck)
        XCTAssertNotNil(store.record(inside))
    }

    func testTheSheetToCheckIsKeptAndAReprintIsComparedWithIt() throws {
        let store = makeStore(keptSheets: 1)
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: 30, height: 44), white = PrintRaster.Bitmap(white: 30, 44)
        var entry = record("checked", area: area, sent: Date(timeIntervalSinceNow: -90 * 86400))
        entry.scanCheck = smallCheck()
        try store.add(entry, sheet: white)
        for index in 0..<3 { try store.add(record("other-\(index)", area: area), sheet: white) }
        XCTAssertEqual(store.record(entry.id)?.hasSheet, true, "kept until the check is forgotten")
        XCTAssertEqual(store.history.filter(\.hasSheet).count, 2)

        let old = measurement([[60, 10, 10], [80, 0, 0], [15, 0, 0]], at: Date(timeIntervalSinceNow: -80 * 86400))
        store.addScanMeasurement(old, to: entry.id)
        let reprint = try store.duplicate(entry.id, as: .sent)
        XCTAssertEqual(reprint.scanCheck?.measurements, [], "another print: measured on its own")
        let new = measurement([[62, 10, 10], [80, 0, 0], [15, 0, 0]])
        store.addScanMeasurement(new, to: reprint.id)

        let model = ScanCheckModel(store: store)
        XCTAssertEqual(model.sheets.map(\.id), [reprint.id, entry.id])
        XCTAssertEqual(model.current?.id, reprint.id)
        let current = try XCTUnwrap(model.current)
        XCTAssertEqual(model.measurements(of: current), [new])
        XCTAssertEqual(model.earlier(than: new, of: current).map(\.id), [old.id])
        XCTAssertEqual(model.earlier(than: old, of: current).count, 0)

        let folder = try XCTUnwrap(store.folder)
        XCTAssertEqual(PrintRecordStore(folder: folder, keptSheets: 1).record(entry.id)?.scanCheck?.areas, smallCheck().areas, "read again")
        model.forget(try XCTUnwrap(store.record(entry.id)))
        XCTAssertNil(store.record(entry.id)?.scanCheck)
        XCTAssertEqual(store.record(entry.id)?.hasSheet, false, "an old sheet like the others again")
    }

    /// The whole way in the window's model: a sheet of the history, its areas, a scan file, the result.
    func testASheetOfTheHistoryIsMeasuredFromAScanFile() async throws {
        let suite = "selphy-scancheck-\(UUID().uuidString)"
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let profile = try profileURL()
        try settings.chooseProfile(at: profile)
        settings.rememberScannerProfile(bookmark: try Bookmarks.make(profile), name: "scan.icc")
        let store = makeStore()
        let sent = try raster(.landscape)
        let entry = try store.add(record("landscape", area: BorderlessRaster.postcard.area), sheet: sent)
        let model = ScanCheckModel(store: store)
        XCTAssertNil(model.current)
        XCTAssertEqual(model.others.map(\.id), [entry.id])
        await model.add(entry, settings: settings)
        let current = try XCTUnwrap(model.current, model.message?.text ?? "")

        let folder = try XCTUnwrap(store.folder)
        let file = folder.appendingPathComponent("scan.png")
        try PrintRecordStore.write(glass(BorderlessRaster.postcard.onPaper(sent)), to: file)
        await model.measure(current, scan: file, settings: settings)
        let measured = try XCTUnwrap(model.current?.scanCheck?.measurements.first, model.message?.text ?? "")
        XCTAssertEqual(measured.scan, "scan.png")
        XCTAssertEqual(measured.profile, "scan.icc")
        XCTAssertEqual(model.message?.kind, .success)
        XCTAssertLessThan(try XCTUnwrap(current.scanCheck).mean(try XCTUnwrap(current.scanCheck).differences(measured)), 1.5)

        // Another print in the scanner: the corners are asked for.
        try PrintRecordStore.write(glass(BorderlessRaster.postcard.onPaper(try raster(.market))), to: file)
        await model.measure(current, scan: file, settings: settings)
        XCTAssertNotNil(model.unaligned)
        XCTAssertEqual(model.message?.kind, .warning)
        XCTAssertEqual(model.current?.scanCheck?.measurements.count, 1)
        XCTAssertEqual(model.chosen, current.id, "it stays on screen while its corners are marked, whatever is printed meanwhile")
        XCTAssertFalse(model.isWorking)

        // Marked by hand, that print is still another one, and the corners can be marked again.
        let left = 130.0, top = 210.0, right = 130.0 + 1748, bottom = 210.0 + 1181
        let corners = [CGPoint(x: left, y: bottom), CGPoint(x: left, y: top), CGPoint(x: right, y: top), CGPoint(x: right, y: bottom)]
        await model.measure(current, corners: corners, settings: settings)
        XCTAssertEqual(model.message?.text, ScanCheckAnalysis.Problem.notFoundByHand.localizedDescription)
        XCTAssertNotNil(model.unaligned)

        // The right print, once its corners are marked, is measured.
        model.scan = (scan(glass(BorderlessRaster.postcard.onPaper(sent))), "marked.png")
        await model.measure(current, corners: corners, settings: settings)
        XCTAssertEqual(model.message?.kind, .success, model.message?.text ?? "")
        XCTAssertEqual(model.current?.scanCheck?.measurements.map(\.scan).contains("marked.png"), true)
        XCTAssertNil(model.unaligned)
    }

    // MARK: A printed ColorChecker

    func testAPrintedColorCheckerIsMeasuredPatchByPatch() throws {
        let profile = try printerProfile()
        XCTAssertFalse(CheckerSheet.offered.contains { $0.id == "classic-1976" })
        XCTAssertEqual(CheckerSheet.offered.count, ReferenceSet.builtIn.count - 1)
        XCTAssertEqual(CheckerSheet.offered(id: "classic-1976").id, ReferenceSet.defaultID)

        let (made, check) = try CheckerSheet.make(.default, printerICC: profile, caption: "ColorChecker, before November 2014")
        XCTAssertEqual(check.areas.map(\.name), ReferenceSet.default.patches.map(\.name))
        XCTAssertEqual(check.chart, ReferenceSet.defaultID)
        XCTAssertFalse(check.areas.contains { $0.beyondThePrinter != nil }, "the SELPHY reaches every colour of the Classic")
        for withBorder in [false, true] {
            let (raster, area) = CheckerSheet.raster(made, withBorder: withBorder)
            let sheet = ScanCheckAnalysis.onPaper(raster, area: area)
            // Each area lies inside its patch, and the white on bare paper.
            for rect in check.areas {
                let first = (rect.y * sheet.width + rect.x) * 4, last = ((rect.y + rect.size - 1) * sheet.width + rect.x + rect.size - 1) * 4
                XCTAssertEqual(sheet.pixels[first..<first + 3], sheet.pixels[last..<last + 3])
                XCTAssertNotEqual(Array(sheet.pixels[first..<first + 3]), [255, 255, 255])
            }
            let white = try XCTUnwrap(check.white)
            XCTAssertEqual(sheet.pixels[(white.y * sheet.width + white.x) * 4], 255)
            guard !withBorder else { continue }
            let image = scan(glass(sheet))
            let alignment = try ScanCheckAnalysis.align(sheet, in: image)
            let measured = try ScanCheckAnalysis.measure(check, in: image, at: alignment, scannerICC: profile, profileName: "p", scanName: "s", byHand: false, notes: "48 bit")
            XCTAssertLessThan(check.differences(measured).max() ?? 9, 1.5)
            XCTAssertEqual(measured.notes, "48 bit")
        }
        // A chart printed another day has the same areas: the two can be compared.
        XCTAssertTrue(check.isComparable(with: try CheckerSheet.make(.default, printerICC: profile, caption: "another day").check))
    }

    func testTheSGFitsTheSheet() throws {
        let (sheet, check) = try CheckerSheet.make(CheckerSheet.offered(id: "sg-after-2014"), printerICC: try printerProfile(), caption: "SG")
        XCTAssertEqual([sheet.width, sheet.height], [PrintRaster.postcardWidth, PrintRaster.postcardHeight])
        XCTAssertEqual(check.areas.count, 140)
        let inside = SheetPaper.withBorder.area
        XCTAssertTrue(check.areas.allSatisfy { $0.x > inside.x && $0.y > inside.y && $0.x + $0.size < inside.x + inside.width && $0.y + $0.size < inside.y + inside.height })
        XCTAssertTrue(check.areas.contains { $0.beyondThePrinter != nil })
        // Upright, A1 is at the bottom left: the chart is looked at with the long side across.
        let a1 = check.areas[0], n10 = check.areas[139]
        XCTAssertTrue(a1.x < n10.x && a1.y > n10.y)
    }

    func testAColorCheckerWaitsInThePrintQueue() async throws {
        let suite = "selphy-scancheck-\(UUID().uuidString)"
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        try settings.chooseProfile(at: try profileURL())
        let store = makeStore(), model = ScanCheckModel(store: store)
        await model.addChecker(.default, printing: false, with: PrintQueueModel(store: store), settings: settings, in: nil)
        XCTAssertEqual(model.message?.kind, .success, model.message?.text ?? "")
        let queued = try XCTUnwrap(store.queue.first)
        XCTAssertEqual(queued.scanCheck?.areas.count, 24)
        XCTAssertEqual(queued.intent, RenderingIntent.relativeColorimetric.rawValue)
        XCTAssertNil(model.current, "nothing to scan before it is printed")
        store.markSent(queued.id, printer: "Canon SELPHY CP1500", paper: PrinterSetup.borderlessPostcard)
        XCTAssertEqual(model.current?.id, queued.id)
    }

    // MARK: Notes and report

    func testEachScannerProfileKeepsItsOwnNotes() throws {
        let suite = "selphy-scancheck-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.scannerNotes(for: ""), "")
        XCTAssertEqual(settings.scannerNotes(for: "other.icc"), "")
        XCTAssertTrue(settings.scannerNotes(for: "cc.icc").contains("ProPhoto RGB"))
        settings.setScannerNotes("600 dpi", for: "other.icc")
        settings.setScannerNotes("", for: "cc.icc")
        let again = AppSettings(defaults: defaults)
        XCTAssertEqual(again.scannerNotes(for: "other.icc"), "600 dpi")
        XCTAssertEqual(again.scannerNotes(for: "cc.icc"), "", "emptied by the user: it stays empty")
    }

    func testTheReportHasEveryArea() throws {
        let (sheet, made) = try CheckerSheet.make(CheckerSheet.offered(id: "sg-before-2014"), printerICC: try printerProfile(), caption: "SG")
        var check = made
        let measured = ScanCheck.Measurement(date: Date(), scan: "scan.tif", profile: "scan.icc", printed: check.areas.map(\.expected), whiteMeasured: true,
                                             resolution: 300, notes: "Color balance None")
        check.measurements = [measured]
        var entry = record("A/B: SG", area: BorderlessRaster.postcard.area)
        entry.scanCheck = check
        let report = ScanReport(record: entry, check: check, measurement: measured)
        XCTAssertFalse(report.fileName.contains("/") || report.fileName.contains(":"))
        let document = try XCTUnwrap(PDFDocument(data: try report.pdf(sheet: try PrintRaster.image(from: sheet))))
        XCTAssertEqual(document.pageCount, report.pageCount)
        XCTAssertEqual(report.pageCount, 6)
        let text = document.string ?? ""
        for expected in ["N10", "scan.tif", "Color balance None"] { XCTAssertTrue(text.contains(expected), "\(expected) is missing") }
    }
}
