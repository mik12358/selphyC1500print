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

    /// The catalogue: every style has its own name and belongs to the submenu that lists it.
    func testEveryStyleHasADesign() {
        let titles = SheetStyle.allCases.map(\.design.title)
        XCTAssertEqual(Set(titles).count, titles.count, "titles are distinct")
        XCTAssertFalse(titles.contains(""))
        XCTAssertEqual(SheetStyle.Group.allCases.flatMap(\.styles).count, SheetStyle.allCases.count)
        XCTAssertEqual(SheetStyle.Group.noFrame.styles, [.plain])
        XCTAssertTrue(SheetStyle.Group.allCases.allSatisfy { !$0.styles.isEmpty }, "no empty submenu")
        XCTAssertEqual(SheetStyle.Group.allCases.count, 7, "a new submenu needs its own frame tests below")
        XCTAssertEqual(SheetStyle.stampPostmark.usesPlace, true)
        XCTAssertEqual(SheetStyle.washi.usesCaption, false)
    }

    // The two checks below draw every frame at print size: one test per submenu, so that the
    // parallel runner in CI spreads them over its processes (one test of all the frames took
    // a minute and a half and ran last). Every style belongs to a submenu (testEveryStyleHasADesign).

    func testEveryCaptionLeavesThePhotoUntouched() throws { try checkPhotoUntouched(SheetStyle.Group.captions.styles) }
    func testEveryStampLeavesThePhotoUntouched() throws { try checkPhotoUntouched(SheetStyle.Group.stamps.styles) }
    func testEveryClassicFrameLeavesThePhotoUntouched() throws { try checkPhotoUntouched(SheetStyle.Group.classic.styles) }
    /// Rounded corners (2.4): white outside the curve, the same at the four corners, and every other dot of the photo as it was;
    /// a thin white border around it alone on the sheet, its whole place with others, panoramas in long places included.
    func testRoundedCornersLeaveOutOnlyTheTips() throws {
        for (layout, source) in [(SheetLayout.one, photo(width: 400, height: 600)), (.two, photo(width: 600, height: 400)),
                                 (.two, photo(width: 810, height: 300)), (.three, photo(width: 810, height: 300)), (.four, photo(width: 300, height: 450))] {
            let size = CGSize(width: source.width, height: source.height), decoration = decoration(.rounded)
            let sizes = [CGSize?](repeating: size, count: layout.rawValue)
            let cell = PrintRaster.cells(for: layout, photos: sizes, width: postcard.width, height: postcard.height, decoration: decoration)[0]
            let plain = PrintRaster.cells(for: layout, photos: sizes, width: postcard.width, height: postcard.height, decoration: SheetDecoration())[0]
            XCTAssertEqual(cell, plain, "\(layout): the same places as without a frame")
            let painter = SheetPainter(decoration: decoration, layout: layout)
            let (bounds, turn) = painter.upright(cell: cell, photoLandscape: source.width > source.height)
            let rect = painter.framedPhotoRect(photo: size, cell: cell)
            let margin = layout == .one ? 35 : 0
            XCTAssertTrue(bounds.insetBy(dx: CGFloat(margin), dy: CGFloat(margin)).contains(CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)))
            var framed = try painter.framedCell(photo: source, cell: cell, texts: SheetTexts(), index: 0)
            // Turned back: a quarter turn is undone by three more.
            if turn { for _ in 0..<3 { framed = PrintRaster.turned(framed) } }
            let scaled = try PrintRaster.resampled(source, width: rect.width, height: rect.height)
            let radius = 0.12 * Double(min(rect.width, rect.height))
            var changedInside = 0, leftOutside = 0
            for y in 0..<rect.height {
                for x in 0..<rect.width {
                    let dx = radius - 0.5 - Double(min(x, rect.width - 1 - x)), dy = radius - 0.5 - Double(min(y, rect.height - 1 - y))
                    let distance = dx > 0 && dy > 0 ? (dx * dx + dy * dy).squareRoot() : 0
                    let s = (y * rect.width + x) * 4, d = ((rect.y + y) * framed.width + rect.x + x) * 4
                    if distance < radius - 0.51, scaled.pixels[s..<(s + 3)] != framed.pixels[d..<(d + 3)] { changedInside += 1 }
                    if distance > radius + 0.51, framed.pixels[d..<(d + 3)].contains(where: { $0 != 255 }) { leftOutside += 1 }
                }
            }
            XCTAssertEqual(changedInside, 0, "\(layout): the photo inside the curve")
            XCTAssertEqual(leftOutside, 0, "\(layout): white outside it")
        }
    }

    /// Three per sheet: the month beside the photo, which has the left half of its strip; elsewhere under it, as always.
    func testTheMonthIsBesideThePhotoInAStrip() {
        for layout in SheetLayout.allCases {
            let cell = PrintRaster.cells(for: layout, width: postcard.width, height: postcard.height)[0]
            let bounds = CGRect(x: 0, y: 0, width: cell.width, height: cell.height)
            let window = SheetPainter(decoration: decoration(.calendar), layout: layout)
                .photoWindow(in: bounds, photo: CGSize(width: 1500, height: 1000)).rect
            XCTAssertEqual(SheetPainter.monthIsBeside(bounds), layout == .three, "\(layout)")
            if layout == .three {
                XCTAssertLessThanOrEqual(window.maxX, bounds.width * 0.48 + 1)
                XCTAssertGreaterThan(window.width, bounds.width * 0.4)
            } else {
                XCTAssertLessThanOrEqual(window.maxY, bounds.height * 0.4 + 1, "\(layout)")
            }
        }
    }

    func testTheCalendarLeavesThePhotoUntouched() throws { try checkPhotoUntouched(SheetStyle.Group.calendar.styles) }
    func testEveryChristmasFrameLeavesThePhotoUntouched() throws { try checkPhotoUntouched(SheetStyle.Group.christmas.styles) }
    func testEveryOccasionFrameLeavesThePhotoUntouched() throws { try checkPhotoUntouched(SheetStyle.Group.occasions.styles) }

    func testWholeSheetsWithoutFrameHaveThePrintableSizeAndAreTheSameEveryTime() throws { try checkWholeSheets(SheetStyle.Group.noFrame.styles) }
    func testWholeSheetsWithCaptionsHaveThePrintableSizeAndAreTheSameEveryTime() throws { try checkWholeSheets(SheetStyle.Group.captions.styles) }
    func testWholeSheetsWithStampsHaveThePrintableSizeAndAreTheSameEveryTime() throws { try checkWholeSheets(SheetStyle.Group.stamps.styles) }
    func testWholeSheetsWithClassicFramesHaveThePrintableSizeAndAreTheSameEveryTime() throws { try checkWholeSheets(SheetStyle.Group.classic.styles) }
    func testWholeCalendarSheetsHaveThePrintableSizeAndAreTheSameEveryTime() throws { try checkWholeSheets(SheetStyle.Group.calendar.styles) }
    func testWholeChristmasSheetsHaveThePrintableSizeAndAreTheSameEveryTime() throws { try checkWholeSheets(SheetStyle.Group.christmas.styles) }
    func testWholeOccasionSheetsHaveThePrintableSizeAndAreTheSameEveryTime() throws { try checkWholeSheets(SheetStyle.Group.occasions.styles) }

    /// Every frame, on a place that lies like the photo: the photo's pixels in the framed place
    /// are exactly the photo scaled to the window the frame leaves.
    /// The frame's colours are converted for the printer (1.4); the photo's never.
    private func checkPhotoUntouched(_ styles: [SheetStyle]) throws {
        XCTAssertFalse(styles.isEmpty)
        var colours: FrameColours?
        if let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"] {
            colours = try FrameColours.make(printerICC: Data(contentsOf: URL(fileURLWithPath: path)), intent: .perceptual,
                                            blackPointCompensation: true, purpose: .print)
        }
        for style in styles where style != .plain {
            for (layout, source) in [(SheetLayout.one, photo(width: 400, height: 600)), (.two, photo(width: 600, height: 400)),
                                     (.three, photo(width: 600, height: 400)), (.four, photo(width: 300, height: 450))] {
                var decoration = self.decoration(style)
                decoration.colours = colours
                let painter = SheetPainter(decoration: decoration, layout: layout)
                let cell = PrintRaster.cells(for: layout, width: postcard.width, height: postcard.height)[0]
                let framed = try painter.framedCell(photo: source, cell: cell, texts: decoration.texts[0], index: 0)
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
                // (Rounded corners: see testRoundedCornersLeaveOutOnlyTheTips.)
                if style == .rounded { continue }
                XCTAssertEqual(differences, 0, "\(style) \(layout): nothing drawn on the photo")
                // The frame draws something around it (all but the plain sheet).
                var marked = 0
                for index in stride(from: 0, to: framed.pixels.count, by: 4)
                where framed.pixels[index] != 255 || framed.pixels[index + 1] != 255 || framed.pixels[index + 2] != 255 { marked += 1 }
                XCTAssertGreaterThan(marked, rect.width * rect.height + 100, "\(style) \(layout): the frame is drawn")
            }
        }
    }

    private func checkWholeSheets(_ styles: [SheetStyle]) throws {
        XCTAssertFalse(styles.isEmpty)
        let landscape = photo(width: 600, height: 400)
        for style in styles {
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

    /// The stamp with postmark draws its postmark with two and four photos per sheet too (owner's
    /// report and choice, 2026-12-13: it came out the same as the plain stamp), smaller, beside the
    /// stamp in a place wider than tall and under it in a place taller than wide; the photo is made
    /// smaller to leave it room. One photo per sheet keeps the design as it was.
    func testThePostmarkIsDrawnWithSeveralPhotosPerSheet() throws {
        let one = SheetPainter(decoration: decoration(.stampPostmark), layout: .one)
        let sheet = CGRect(x: 0, y: 0, width: postcard.width, height: postcard.height)
        XCTAssertEqual(one.postmarkScale(sheet), 1)
        XCTAssertFalse(one.postmarkBelow(sheet))
        for (layout, source) in [(SheetLayout.two, photo(width: 600, height: 400)), (.four, photo(width: 300, height: 450)),
                                 (.three, photo(width: 600, height: 400)), (.three, photo(width: 400, height: 600)),
                                 (.four, photo(width: 450, height: 300))] {
            let size = CGSize(width: source.width, height: source.height)
            let cell = PrintRaster.cells(for: layout, width: postcard.width, height: postcard.height)[0]
            let turned = PrintRaster.needsTurn(width: source.width, height: source.height, area: cell)
            let bounds = turned ? CGRect(x: 0, y: 0, width: cell.height, height: cell.width)
                                : CGRect(x: 0, y: 0, width: cell.width, height: cell.height)
            let postmark = SheetPainter(decoration: decoration(.stampPostmark), layout: layout)
            let stamp = SheetPainter(decoration: decoration(.stamp), layout: layout)
            let k = postmark.postmarkScale(bounds)
            XCTAssertGreaterThan(k, 0.3, "\(layout)")
            XCTAssertLessThan(k, 1, "\(layout): smaller than on a whole sheet")
            XCTAssertEqual(postmark.postmarkBelow(bounds), bounds.height > bounds.width, "\(layout)")
            let withPostmark = postmark.photoWindow(in: bounds, photo: size).rect
            let plain = stamp.photoWindow(in: bounds, photo: size).rect
            if layout == .three {
                // A strip is long enough for both.
                XCTAssertLessThanOrEqual(withPostmark.width, plain.width, "\(layout)")
            } else {
                XCTAssertLessThan(withPostmark.width, plain.width, "\(layout): the photo makes room for the postmark")
            }
            let places = Array(repeating: Optional(source), count: layout.rawValue)
            let a = try PrintRaster.renderDecorated(places: places, layout: layout, area: postcard, fit: .fit, decoration: decoration(.stampPostmark))
            let b = try PrintRaster.renderDecorated(places: places, layout: layout, area: postcard, fit: .fit, decoration: decoration(.stamp))
            XCTAssertNotEqual(a, b, "\(layout): not the same sheet as the plain stamp")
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
        for language in [AppLanguage.italian, .english] {
            func holidays(_ year: Int, _ month: Int) -> Set<Int> { SheetPainter.holidays(year: year, month: month, language: language) }
            XCTAssertEqual(holidays(2027, 3), [29])           // Easter 28 March 2027
            XCTAssertEqual(holidays(2027, 1), [1, 6])
            XCTAssertEqual(holidays(2026, 4), [6, 25])        // Easter 5 April 2026
            XCTAssertEqual(holidays(2026, 12), [8, 25, 26])
            XCTAssertEqual(holidays(2025, 10), [])
            XCTAssertEqual(holidays(2026, 10), [4], "Saint Francis, since 2026")
        }
    }

    /// The other languages: the holidays of the whole country. Easter 28 March 2027.
    func testTheHolidaysFollowTheLanguage() {
        func year(_ language: AppLanguage) -> [Set<Int>] { (1...12).map { SheetPainter.holidays(year: 2027, month: $0, language: language) } }
        XCTAssertEqual(year(.german), [[1], [], [26, 29], [], [1, 6, 17], [], [], [], [], [3], [], [25, 26]])
        XCTAssertEqual(year(.french), [[1], [], [29], [], [1, 6, 8, 17], [], [14], [15], [], [], [1, 11], [25]])
        XCTAssertEqual(year(.spanish), [[1, 6], [], [26], [], [1], [], [], [15], [], [12], [1], [6, 8, 25]])
    }

    /// The words the app itself writes on the paper, in every language.
    func testTheWordsOnThePaperFollowTheLanguage() {
        let painters = AppLanguage.allCases.map { language in
            var decoration = decoration(.holly)
            decoration.language = language
            return SheetPainter(decoration: decoration, layout: .one)
        }
        XCTAssertEqual(painters.map(\.greeting), ["Merry Christmas", "Buon Natale", "Frohe Weihnachten", "Joyeux Noël", "Feliz Navidad"])
        XCTAssertEqual(painters.map(\.shortGreeting), ["Christmas", "Natale", "Weihnachten", "Noël", "Navidad"])
        let date = PhotoMetadata.parse("2024:04:14 10:32:05")
        XCTAssertEqual(painters.map { $0.longDate(date) }, ["April 14, 2024", "14 aprile 2024", "14. April 2024", "14 avril 2024", "14 de abril de 2024"])
    }

    /// A long caption (the first line of a description from a photo server, say) is made to fit its line.
    func testALongTextIsMadeToFit() {
        func fitted(_ text: String, _ width: CGFloat) -> (string: String, size: CGFloat) {
            SheetPainter.fitted(text, size: 40, maxWidth: width) { SheetPainter.width(of: $0, size: $1, font: .serif) }
        }
        let short = "Val d'Orcia", room = SheetPainter.width(of: short, size: 40, font: .serif)
        XCTAssertEqual(fitted(short, room).size, 40, "a text that fits is as it was")
        XCTAssertEqual(fitted(short, room).string, short)
        let smaller = fitted(short, room * 0.8)
        XCTAssertEqual(smaller.string, short, "whole, only smaller")
        XCTAssertTrue((20..<40).contains(smaller.size))
        XCTAssertLessThanOrEqual(SheetPainter.width(of: short, size: smaller.size, font: .serif), room * 0.8)
        let long = fitted(String(repeating: "una lunga passeggiata ", count: 100), 900)
        XCTAssertEqual(long.size, 20, "never smaller than half")
        XCTAssertTrue(long.string.hasPrefix("una lunga passeggiata") && long.string.hasSuffix("…"))
        XCTAssertLessThanOrEqual(SheetPainter.width(of: long.string, size: 20, font: .serif), 900)
        XCTAssertEqual(fitted("", 10).string, "")
    }

    /// Nothing of a long caption comes near the edge a borderless print trims, nor over the year of the stamp.
    func testALongCaptionStaysOnTheSheet() throws {
        let long = String(repeating: "Una lunga passeggiata in Val d'Orcia ", count: 8)
        for style in SheetStyle.allCases where style.usesCaption {
            for (layout, source) in [(SheetLayout.one, photo(width: 400, height: 600)), (.two, photo(width: 600, height: 400))] {
                let painter = SheetPainter(decoration: decoration(style), layout: layout)
                let cell = PrintRaster.cells(for: layout, width: postcard.width, height: postcard.height)[0]
                func framed(_ caption: String) throws -> PrintRaster.Bitmap {
                    try painter.framedCell(photo: source, cell: cell, texts: SheetTexts(caption: caption, date: nil), index: 0)
                }
                let without = try framed(""), with = try framed(long)
                let edge = Int(2.5 * painter.mm)
                var changed = 0, nearTheEdge = 0
                for y in 0..<with.height {
                    for x in 0..<with.width {
                        let i = (y * with.width + x) * 4
                        guard with.pixels[i] != without.pixels[i] || with.pixels[i + 1] != without.pixels[i + 1]
                            || with.pixels[i + 2] != without.pixels[i + 2] else { continue }
                        changed += 1
                        if x < edge || x >= with.width - edge { nearTheEdge += 1 }
                    }
                }
                XCTAssertGreaterThan(changed, 100, "\(style) \(layout): the caption is written")
                XCTAssertEqual(nearTheEdge, 0, "\(style) \(layout)")
            }
        }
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

    /// The clocks went from 2 to 3 on 31 March 2024 in Rome: a camera left on winter time wrote 02:30.
    func testATimeSkippedByTheClocksIsStillADate() throws {
        let rome = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        let date = try XCTUnwrap(PhotoMetadata.parse("2024:03:31 02:30:00", in: rome))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = rome
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date),
                       DateComponents(year: 2024, month: 3, day: 31, hour: 3, minute: 30))
        for wrong in ["2024:02:31 10:00:00", "2024:13:01 10:00:00", "0000:00:00 00:00:00", "    :  :     :  :  "] {
            XCTAssertNil(PhotoMetadata.parse(wrong, in: rome), wrong)
        }
    }
}
