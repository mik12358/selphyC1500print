import CoreGraphics
import XCTest
@testable import SELPHYCP1500Print

/// Captions, dates and frames (1.2): the photo comes out whole and untouched, the frame only
/// around it, the same every time.
final class SheetDecorationTests: XCTestCase {
    private let postcard = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)

    /// A photo with a different colour at every pixel, so that any change shows.
    private func photo(width: Int, height: Int) -> PrintRaster.Bitmap {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                pixels[i] = UInt8(x * 255 / max(1, width - 1))
                pixels[i + 1] = UInt8(y * 255 / max(1, height - 1))
                pixels[i + 2] = UInt8((x * 7 + y * 13) % 256)
            }
        }
        return PrintRaster.Bitmap(width: width, height: height, pixels: pixels)
    }

    private func decoration(_ style: SheetStyle) -> SheetDecoration {
        let date = PhotoMetadata.parse("2024:04:14 10:32:05")
        let texts = SheetTexts(caption: "Val d'Orcia, in primavera", date: date, place: "Siena")
        return SheetDecoration(style: style, texts: Array(repeating: texts, count: 4), calendarYear: 2027, calendarMonth: 1,
                               greetingYear: 2026, language: .italian)
    }

    /// Temporary: prints a digest of every framed sheet, to compare two builds.
    func testPrintFrameDigests() throws {
        var lines: [String] = []
        for style in SheetStyle.allCases {
            for (layout, source) in [(SheetLayout.one, photo(width: 400, height: 600)), (.one, photo(width: 600, height: 400)),
                                     (.two, photo(width: 600, height: 400)), (.four, photo(width: 300, height: 450))] {
                let places: [PrintRaster.Bitmap?] = (0..<layout.rawValue).map { $0 == layout.rawValue - 1 && layout != .one ? nil : source }
                let sheet = try PrintRaster.renderDecorated(places: places, layout: layout, area: postcard, fit: .fit, decoration: decoration(style))
                var hash: UInt64 = 0xcbf29ce484222325
                for byte in sheet.pixels { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
                lines.append("\(style)-\(layout)-\(source.width)x\(source.height)=\(String(hash, radix: 16))")
            }
        }
        XCTFail("FRAME-DIGESTS " + lines.joined(separator: " "))
    }

    /// Every frame, on a place that lies like the photo: the photo's pixels in the framed place
    /// are exactly the photo scaled to the window the frame leaves.
    func testEveryFrameLeavesThePhotoUntouched() throws {
        for style in SheetStyle.allCases where style != .plain {
            for (layout, source) in [(SheetLayout.one, photo(width: 400, height: 600)), (.two, photo(width: 600, height: 400)),
                                     (.four, photo(width: 300, height: 450))] {
                let painter = SheetPainter(decoration: decoration(style), layout: layout)
                let cell = PrintRaster.cells(for: layout, width: postcard.width, height: postcard.height)[0]
                let framed = try painter.framedCell(photo: source, cell: cell, texts: decoration(style).texts[0], index: 0)
                XCTAssertEqual(framed.width, cell.width, "\(style) \(layout)")
                XCTAssertEqual(framed.height, cell.height, "\(style) \(layout)")
                let bounds = CGRect(x: 0, y: 0, width: cell.width, height: cell.height)
                let window = painter.photoWindow(in: bounds, photo: CGSize(width: source.width, height: source.height))
                let rect = painter.fitRect(photo: CGSize(width: source.width, height: source.height), in: window.rect)
                XCTAssertTrue(bounds.contains(CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)), "\(style) \(layout): photo inside its place")
                let ratio = Double(rect.width) / Double(rect.height), original = Double(source.width) / Double(source.height)
                XCTAssertEqual(ratio, original, accuracy: 0.01, "\(style) \(layout): proportions kept")
                let scaled = try PrintRaster.resampled(source, width: rect.width, height: rect.height)
                var differences = 0
                for y in 0..<rect.height {
                    for x in 0..<rect.width {
                        let s = (y * rect.width + x) * 4, d = ((rect.y + y) * framed.width + rect.x + x) * 4
                        if scaled.pixels[s] != framed.pixels[d] || scaled.pixels[s + 1] != framed.pixels[d + 1]
                            || scaled.pixels[s + 2] != framed.pixels[d + 2] { differences += 1 }
                    }
                }
                XCTAssertEqual(differences, 0, "\(style) \(layout): nothing drawn on the photo")
                // The frame draws something around it (all but the plain sheet).
                var marked = 0
                for index in stride(from: 0, to: framed.pixels.count, by: 4)
                where framed.pixels[index] != 255 || framed.pixels[index + 1] != 255 || framed.pixels[index + 2] != 255 { marked += 1 }
                XCTAssertGreaterThan(marked, rect.width * rect.height + 100, "\(style) \(layout): the frame is drawn")
            }
        }
    }

    func testWholeSheetsHaveThePrintableSizeAndAreTheSameEveryTime() throws {
        let landscape = photo(width: 600, height: 400)
        for style in SheetStyle.allCases {
            for layout in SheetLayout.allCases {
                let places = Array(repeating: Optional(landscape), count: layout.rawValue)
                let a = try PrintRaster.renderDecorated(places: places, layout: layout, area: postcard, fit: .fit, decoration: decoration(style))
                XCTAssertEqual(a.width, postcard.width)
                XCTAssertEqual(a.height, postcard.height)
                let b = try PrintRaster.renderDecorated(places: places, layout: layout, area: postcard, fit: .fit, decoration: decoration(style))
                XCTAssertEqual(a, b, "\(style) \(layout): the preview and the print are the same sheet")
            }
        }
    }

    func testNoFrameIsTheSheetOfBefore() throws {
        let source = photo(width: 600, height: 400)
        let plain = SheetDecoration()
        XCTAssertEqual(try PrintRaster.renderDecorated(places: [source], layout: .one, area: postcard, fit: .fill, decoration: plain),
                       try PrintRaster.render(source, area: postcard, fit: .fill))
        XCTAssertEqual(try PrintRaster.renderDecorated(places: [source, nil], layout: .two, area: postcard, fit: .fit, decoration: plain),
                       try PrintRaster.renderSheet(places: [source, nil], layout: .two, area: postcard))
    }

    func testEmptyPlacesKeepTheFrameBackground() throws {
        let source = photo(width: 300, height: 450)
        let sheet = try PrintRaster.renderDecorated(places: [source, nil, nil, nil], layout: .four, area: postcard, fit: .fit,
                                                    decoration: decoration(.stamp))
        // The bottom-right corner of the sheet is the stamps' backdrop, not white.
        let i = ((postcard.height - 5) * postcard.width + postcard.width - 5) * 4
        XCTAssertEqual(Array(sheet.pixels[i..<i + 3]), [0xE7, 0xE2, 0xD6])
    }

    func testItalianHolidaysIncludeEasterMonday() {
        XCTAssertEqual(SheetPainter.italianHolidays(year: 2027, month: 3), [29])           // Easter 28 March 2027
        XCTAssertEqual(SheetPainter.italianHolidays(year: 2027, month: 1), [1, 6])
        XCTAssertEqual(SheetPainter.italianHolidays(year: 2026, month: 4), [6, 25])        // Easter 5 April 2026
        XCTAssertEqual(SheetPainter.italianHolidays(year: 2026, month: 12), [8, 25, 26])
    }

    func testExifDatesAreRead() {
        let date = PhotoMetadata.parse("2024:04:14 10:32:05")
        XCTAssertNotNil(date)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date!)
        XCTAssertEqual(parts.year, 2024)
        XCTAssertEqual(parts.month, 4)
        XCTAssertEqual(parts.day, 14)
        XCTAssertNil(PhotoMetadata.parse("not a date"))
    }

    func testDateTexts() {
        let painter = SheetPainter(decoration: decoration(.polaroid), layout: .one)
        let date = PhotoMetadata.parse("2024:04:14 10:32:05")
        XCTAssertEqual(painter.numericDate(date), "14.04.2024")
        XCTAssertEqual(painter.postmarkDate(date), "14 IV 24")
        XCTAssertEqual(painter.longDate(date), "14 aprile 2024")
        XCTAssertEqual(painter.longDate(nil), "")
    }
}
