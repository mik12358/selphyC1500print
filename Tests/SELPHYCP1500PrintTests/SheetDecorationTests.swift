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

    /// Temporary check of the move to the frame catalogue: every framed sheet is the same, dot for
    /// dot, as the one the previous code made (digests recorded from its CI run).
    func testFramesAreUnchangedByTheCatalogue() throws {
        let before: [String: String] = [
            "album-four-300x450": "61dbdb34584486d9",
            "album-one-400x600": "8354d41fbab58172",
            "album-one-600x400": "38f648c77c975c70",
            "album-two-600x400": "6c63ddff6d1fbd81",
            "birthday-four-300x450": "370ba8b69c8b65b7",
            "birthday-one-400x600": "e351eb43a8609633",
            "birthday-one-600x400": "c27a300643dd975b",
            "birthday-two-600x400": "1e6a242073aca9e7",
            "calendar-four-300x450": "799d2a1f87805bb8",
            "calendar-one-400x600": "7c850d8b1a304f05",
            "calendar-one-600x400": "4b54f75666c4b875",
            "calendar-two-600x400": "c719b1d96f21082b",
            "candyCane-four-300x450": "8807fb953684b7ae",
            "candyCane-one-400x600": "a81beb346d41b20c",
            "candyCane-one-600x400": "1cdd567ac216b1ee",
            "candyCane-two-600x400": "52faae8fafc09834",
            "classic-four-300x450": "cccb72874b4a342",
            "classic-one-400x600": "97a48b73e3a90c65",
            "classic-one-600x400": "bc91d0b2157f20a8",
            "classic-two-600x400": "4a4c830440d9feff",
            "dateOnly-four-300x450": "558b45fbf9560131",
            "dateOnly-one-400x600": "bc3ccd6577d2c4af",
            "dateOnly-one-600x400": "ec2632596b0bfff5",
            "dateOnly-two-600x400": "aa566b94e14d6f0f",
            "deckle-four-300x450": "35f78e6f1ca94c49",
            "deckle-one-400x600": "6ee80ed9f6402269",
            "deckle-one-600x400": "e38f91648bde70e3",
            "deckle-two-600x400": "160a8edd2f550942",
            "film-four-300x450": "948b10f43f34f96d",
            "film-one-400x600": "e68c31d246278f04",
            "film-one-600x400": "9ad1f009e223851c",
            "film-two-600x400": "72e20053dbcdee3c",
            "greenGold-four-300x450": "9d45bb4db7b2d6ce",
            "greenGold-one-400x600": "bdf00a62710eaaf0",
            "greenGold-one-600x400": "3c63b230c8f146fa",
            "greenGold-two-600x400": "f36863e78bf4d4c1",
            "holly-four-300x450": "e137b860199f3b29",
            "holly-one-400x600": "c885d8588c17e1c0",
            "holly-one-600x400": "26a0b1257a0a4ddd",
            "holly-two-600x400": "ac3bbd90bd281bd9",
            "mat-four-300x450": "2c59b6bfb947fa26",
            "mat-one-400x600": "4872796f7c3a23fe",
            "mat-one-600x400": "c0340cdf0b3635ed",
            "mat-two-600x400": "62aee9e512fbf81c",
            "plain-four-300x450": "ffbe981f98bc08e5",
            "plain-one-400x600": "5f4ac527f7efc45d",
            "plain-one-600x400": "97b3724e225bb8b4",
            "plain-two-600x400": "f62a95d0cf27fd6c",
            "polaroid-four-300x450": "26f9ecad8df29ff7",
            "polaroid-one-400x600": "8a5ff35df1ade457",
            "polaroid-one-600x400": "e07a8bdbe492a943",
            "polaroid-two-600x400": "966f3a5b5cc8a2e1",
            "snowflakes-four-300x450": "ff0725629258fc55",
            "snowflakes-one-400x600": "3f4ffbfb9dea9490",
            "snowflakes-one-600x400": "150cdfcfab4c644f",
            "snowflakes-two-600x400": "21a6f615e753fe72",
            "stamp-four-300x450": "3481a666468a08d5",
            "stamp-one-400x600": "790668be1160a7c8",
            "stamp-one-600x400": "c0e4ad2dd5fd07fd",
            "stamp-two-600x400": "e42542f136ec3cec",
            "stampPostmark-four-300x450": "3481a666468a08d5",
            "stampPostmark-one-400x600": "6a61c7f3ed84526e",
            "stampPostmark-one-600x400": "46f0ff8c5e796c20",
            "stampPostmark-two-600x400": "e42542f136ec3cec",
            "stampValue-four-300x450": "f32f42093020a938",
            "stampValue-one-400x600": "42994859b8478151",
            "stampValue-one-600x400": "1af4e299decb5d32",
            "stampValue-two-600x400": "99e23932bdcb4e12",
            "typewriter-four-300x450": "4a7d9224c2d74ba4",
            "typewriter-one-400x600": "dc1b2aabe14ada88",
            "typewriter-one-600x400": "767048be78b1882",
            "typewriter-two-600x400": "4ac24e258516d477",
            "valentine-four-300x450": "83fb81ad60ef3bc",
            "valentine-one-400x600": "963d8c627cc77e89",
            "valentine-one-600x400": "40b3ca318de1668d",
            "valentine-two-600x400": "259ed9d148abd670",
            "washi-four-300x450": "6d992e4ddae9c049",
            "washi-one-400x600": "d1260523e8b9683e",
            "washi-one-600x400": "5bc09286ce1a67d6",
            "washi-two-600x400": "8c2a90703fcaa40"
        ]
        var lines: [String] = []
        for style in SheetStyle.allCases {
            for (layout, source) in [(SheetLayout.one, photo(width: 400, height: 600)), (.one, photo(width: 600, height: 400)),
                                     (.two, photo(width: 600, height: 400)), (.four, photo(width: 300, height: 450))] {
                let places: [PrintRaster.Bitmap?] = (0..<layout.rawValue).map { $0 == layout.rawValue - 1 && layout != .one ? nil : source }
                let sheet = try PrintRaster.renderDecorated(places: places, layout: layout, area: postcard, fit: .fit, decoration: decoration(style))
                var hash: UInt64 = 0xcbf29ce484222325
                for byte in sheet.pixels { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
                let key = "\(style)-\(layout)-\(source.width)x\(source.height)"
                if before[key] != String(hash, radix: 16) { lines.append(key) }
            }
        }
        XCTAssertEqual(lines, [], "sheets that changed")
    }

    /// The catalogue: every style has its own name and belongs to the submenu that lists it.
    func testEveryStyleHasADesign() {
        let titles = SheetStyle.allCases.map(\.design.title)
        XCTAssertEqual(Set(titles).count, titles.count, "titles are distinct")
        XCTAssertFalse(titles.contains(""))
        XCTAssertEqual(SheetStyle.Group.allCases.flatMap(\.styles).count, SheetStyle.allCases.count)
        XCTAssertEqual(SheetStyle.Group.noFrame.styles, [.plain])
        XCTAssertTrue(SheetStyle.Group.allCases.allSatisfy { !$0.styles.isEmpty }, "no empty submenu")
        XCTAssertEqual(SheetStyle.stampPostmark.usesPlace, true)
        XCTAssertEqual(SheetStyle.washi.usesCaption, false)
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
