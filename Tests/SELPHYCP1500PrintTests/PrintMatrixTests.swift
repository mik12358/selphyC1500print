import AppKit
import XCTest
@testable import SELPHYCP1500Print

/// Every kind of sheet the app can make, on the Postcard borderless and with a border: always of the size
/// the printer prints dot for dot on that paper, with the photos where the preview shows them, and the
/// same again from the print queue.
final class PrintMatrixTests: XCTestCase {
    private let selphy = "Canon SELPHY CP1500"

    /// The paper as printing on it sees it.
    private func target(_ paper: SheetPaper) -> PrintService.SheetTarget {
        switch paper {
        case .borderless: .init(printable: SheetPaper.borderless.area, printer: selphy, paper: PrinterSetup.borderlessPostcard)
        case .withBorder: .init(printable: SheetPaper.sentWithBorder, printer: selphy, paper: PrinterSetup.borderedPostcard, withBorder: true)
        }
    }

    private func photo(_ width: Int, _ height: Int) throws -> CGImage {
        var picture = PrintRaster.Bitmap(white: width, height)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                picture.pixels[i] = UInt8(20 + 100 * x / width)
                picture.pixels[i + 1] = UInt8(20 + 100 * y / height)
                picture.pixels[i + 2] = 60
            }
        }
        return try PrintRaster.image(from: picture)
    }

    /// The sheet as it stays on the paper, after the checks that hold for every sheet.
    private func printed(_ places: [CGImage?], on paper: SheetPaper, layout: SheetLayout, fit: PrintFit = .fit,
                         position: CropPosition = .centre, decoration: SheetDecoration = SheetDecoration(), _ what: String) throws -> PrintRaster.Bitmap {
        let target = target(paper), area = target.printable
        let sent = try PrintImageView.makeRaster(places: places, layout: layout, fit: fit, position: position, decoration: decoration,
                                                 area: area, borderless: target.borderless)
        XCTAssertEqual([sent.width, sent.height], paper == .borderless ? [1248, 1872] : [1112, 1646], what)
        XCTAssertEqual([sent.width, sent.height], [target.area.width, target.area.height], what)
        let again = try PrintImageView.makeRaster(stored: sent, area: area, borderless: target.borderless)
        XCTAssertTrue(again == sent, "\(what): the same dots from the queue and the history")
        return target.borderless?.onPaper(sent) ?? sent
    }

    /// The box the photos take up (they are darker than any white).
    private func box(_ sheet: PrintRaster.Bitmap) -> CGRect {
        var x0 = sheet.width, x1 = -1, y0 = sheet.height, y1 = -1
        for y in 0..<sheet.height {
            for x in 0..<sheet.width where sheet.pixels[(y * sheet.width + x) * 4 + 2] < 150 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        return x1 < 0 ? .null : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    private func assertClose(_ a: CGRect, _ b: CGRect, _ what: String, line: UInt = #line) {
        for (p, q) in [(a.minX, b.minX), (a.maxX, b.maxX), (a.minY, b.minY), (a.maxY, b.maxY)] {
            XCTAssertLessThanOrEqual(abs(p - q), 1.5, "\(what): \(a) instead of \(b)", line: line)
        }
    }

    /// One photo: *Fit* and *Fill*, upright, lying, square and very long, where the preview draws it.
    private func checkSinglePhotos(_ paper: SheetPaper) throws {
        let area = target(paper).printable
        for (width, height) in [(600, 900), (900, 600), (700, 700), (1500, 300)] {
            let image = try photo(width, height)
            for fit in PrintFit.allCases {
                let what = "\(paper) \(width)x\(height) \(fit)"
                let sheet = try printed([image], on: paper, layout: .one, fit: fit, what)
                // The preview holds the sheet as the photo lies.
                let turned = width > height
                let bounds = CGRect(x: 0, y: 0, width: turned ? area.height : area.width, height: turned ? area.width : area.height)
                let shown = PrintLayout.imageRect(imageSize: CGSize(width: width, height: height), in: bounds, fit: fit).intersection(bounds)
                let upright = turned ? PrintRaster.turnedClockwise(sheet) : sheet
                assertClose(box(upright), shown, what)
                // The proportions are kept: across and along, the same number of dots for each pixel.
                if fit == .fit {
                    let placed = box(upright)
                    XCTAssertEqual(placed.width / placed.height * CGFloat(height) / CGFloat(width), 1, accuracy: 0.01, what)
                }
            }
        }
    }

    func testOnePhotoBorderless() throws { try checkSinglePhotos(.borderless) }
    func testOnePhotoWithABorder() throws { try checkSinglePhotos(.withBorder) }

    /// Two and four photos, with the smallest and the largest white borders, and an empty place.
    private func checkSeveralPhotos(_ paper: SheetPaper) throws {
        let area = target(paper).printable, image = try photo(600, 900), lying = try photo(900, 600)
        for layout in [SheetLayout.two, .three, .four] {
            for (between, edge) in [(0.0, 2.0), (10, 10), (4, 2)] {
                let spacing = PrintRaster.Spacing(betweenMillimetres: between, edgeMillimetres: edge)
                let what = "\(paper) \(layout) \(between)/\(edge)"
                let cells = PrintRaster.cells(for: layout, width: area.width, height: area.height, spacing: spacing)
                let decoration = SheetDecoration(spacing: spacing)
                let sheet = try printed(cells.indices.map { $0 % 2 == 0 ? image : lying }, on: paper, layout: layout, decoration: decoration, what)
                let rects = cells.map { cell -> CGRect in
                    let turn = cell.width > cell.height
                    let size = PrintRaster.placedSize(width: turn ? 900 : 600, height: turn ? 600 : 900, area: cell, fit: .fit)
                    return CGRect(x: cell.x + (cell.width - size.width) / 2, y: cell.y + (cell.height - size.height) / 2, width: size.width, height: size.height)
                }
                assertClose(box(sheet), rects.reduce(.null) { $0.union($1) }, what)
                for cell in cells {
                    XCTAssertGreaterThanOrEqual(min(cell.x, cell.y, area.width - cell.x - cell.width, area.height - cell.y - cell.height), spacing.edge, what)
                }
                // Only the last place taken: the others stay white.
                let alone = try printed(cells.indices.map { $0 == cells.count - 1 ? image : nil }, on: paper, layout: layout, decoration: decoration, what)
                assertClose(box(alone), rects[cells.count - 1], "\(what), one photo")
            }
        }
    }

    func testSeveralPhotosBorderless() throws { try checkSeveralPhotos(.borderless) }
    func testSeveralPhotosWithABorder() throws { try checkSeveralPhotos(.withBorder) }

    /// The frames: the print is the sheet of the preview, dot for dot, whatever *Image placement* says.
    @MainActor
    private func checkFrames(_ paper: SheetPaper) async throws {
        let area = target(paper).printable, shown = paper.area
        for (width, height) in [(600, 900), (900, 600)] {
            let image = try photo(width, height)
            for style in [SheetStyle.polaroid, .stamp, .calendar, .candyCane] {
                let decoration = SheetDecoration(style: style, calendarYear: 2027, calendarMonth: 2)
                let what = "\(paper) \(width)x\(height) \(style)"
                let sheet = try printed([image], on: paper, layout: .one, fit: .fill, decoration: decoration, what)
                let rendered = await DecoratedSheetPreview.render(image: image, layout: .one, paper: paper, decoration: decoration)
                var preview = try PrintRaster.bitmap(from: try XCTUnwrap(rendered, what))
                if preview.width > preview.height { preview = PrintRaster.turned(preview) }
                var part = PrintRaster.Bitmap(white: area.width, area.height)
                part.paste(preview, x: -shown.x, y: -shown.y)
                XCTAssertTrue(part == sheet, "\(what): the preview and the print are the same sheet")
            }
        }
        // Frames of their own on a sheet of four, and one photo without.
        let image = try photo(600, 900)
        _ = try printed([image, image, nil, image], on: paper, layout: .four,
                        decoration: SheetDecoration(style: .plain, styles: [.polaroid, nil, nil, .stamp]), "\(paper) mixed frames")
    }

    @MainActor func testFramesBorderless() async throws { try await checkFrames(.borderless) }
    @MainActor func testFramesWithABorder() async throws { try await checkFrames(.withBorder) }

    /// A sheet of the queue printed on the other Postcard: whole, never cropped or stretched.
    func testASheetMadeForTheOtherPostcardIsFittedWhole() throws {
        for (from, to) in [(SheetPaper.borderless, SheetPaper.withBorder), (.withBorder, .borderless)] {
            let made = target(from), other = target(to)
            let sheet = try PrintImageView.makeRaster(places: [try photo(600, 600)], layout: .one, fit: .fit, position: .centre, decoration: SheetDecoration(),
                                                      area: made.printable, borderless: made.borderless)
            let sent = try PrintImageView.makeRaster(stored: sheet, area: other.printable, borderless: other.borderless)
            XCTAssertEqual([sent.width, sent.height], [other.area.width, other.area.height])
            let square = box(other.borderless?.onPaper(sent) ?? sent)
            XCTAssertEqual(square.width / square.height, 1, accuracy: 0.01, "\(from) on \(to)")
            XCTAssertEqual(square.midX, CGFloat(other.printable.width) / 2, accuracy: 2)
            XCTAssertEqual(square.midY, CGFloat(other.printable.height) / 2, accuracy: 2)
        }
    }

    /// A sheet saved as a PDF from the print dialog is not a print, and does not take the next ones along.
    @MainActor
    func testASheetSavedAsAPDFIsNotCountedAsPrinted() {
        let printed = PrintService.SentSheet(file: URL(fileURLWithPath: "/tmp/a.png"), title: "a", printer: selphy,
                                             paper: PrinterSetup.borderlessPostcard, sentAt: Date())
        var saved = printed
        saved.isPDF = true
        saved.title = "b"
        XCTAssertEqual(PrintService.Outcome.sent([saved, printed]).printed, [printed])
        XCTAssertTrue(PrintService.Outcome.cancelled(sent: [saved]).printed.isEmpty)
        let info = PrintService.defaultPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = URL(fileURLWithPath: "/tmp/a.pdf")
        PrintService.sendToPrinter(info)
        XCTAssertEqual(info.jobDisposition, .spool)
        XCTAssertNil(info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL])
    }

    /// A SELPHY given another name in System Settings is known by its model.
    func testTheSELPHYIsKnownByItsNameOrItsModel() {
        XCTAssertTrue(PrinterSetup.namesSELPHY("Canon SELPHY CP1500-AirPrint"))
        XCTAssertFalse(PrinterSetup.namesSELPHY("HP LaserJet"))
        XCTAssertFalse(PrinterSetup.isSELPHY("no such printer"))
        XCTAssertFalse(PrinterSetup.isSELPHY(""))
        // The queue of the CI, made with the SELPHY's own PPD.
        if ProcessInfo.processInfo.environment["SELPHY_TEST_PRINT_QUEUE"] != nil,
           let name = NSPrinter.printerNames.first(where: PrinterSetup.namesSELPHY), let status = PrintQueue.status(of: name) ?? nil {
            XCTAssertTrue(PrinterSetup.namesSELPHY(status.makeAndModel), status.makeAndModel)
        }
    }
}
