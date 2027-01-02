import XCTest
@testable import SELPHYCP1500Print

/// The white margin around the only photo of a sheet (exhibition print).
final class PhotoMarginTests: XCTestCase {
    private let postcard = SheetPaper.borderless.area

    private func dots(_ mm: Double) -> Int { Int((mm * 300 / 25.4).rounded()) }

    /// A photo with a mark along its top edge, dark enough not to be taken for paper.
    private func photo(_ width: Int, _ height: Int) -> PrintRaster.Bitmap {
        var pixels = [UInt8](repeating: 90, count: width * height * 4)
        for index in 0..<(width * max(1, height / 10)) { pixels[index * 4] = 200 }
        return PrintRaster.Bitmap(width: width, height: height, pixels: pixels)
    }

    /// The rectangle that is not white.
    private func printed(_ sheet: PrintRaster.Bitmap) -> PrintRaster.PixelRect {
        var minX = sheet.width, minY = sheet.height, maxX = -1, maxY = -1
        for y in 0..<sheet.height {
            for x in 0..<sheet.width where sheet.pixels[(y * sheet.width + x) * 4 + 1] < 200 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        return PrintRaster.PixelRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    func testMillimetresAreKeptWithinTheirRanges() {
        XCTAssertEqual(PhotoMargin(millimetres: 10, extraBelow: 0), PhotoMargin(width: 118))
        XCTAssertEqual(PhotoMargin(millimetres: 0, extraBelow: -4), PhotoMargin(width: 24))
        XCTAssertEqual(PhotoMargin(millimetres: 90, extraBelow: 90), PhotoMargin(width: 354, extraBelow: 236))
    }

    /// The photo keeps its proportions and comes out where the margin says, whole.
    func testAPortraitPhotoWithTheSameMarginAllAround() throws {
        let margin = PhotoMargin(millimetres: 10, extraBelow: 0)
        let sheet = try PrintRaster.render(photo(400, 600), area: postcard, fit: .fill, margin: margin)
        XCTAssertEqual(sheet.width, postcard.width)
        let rect = printed(sheet)
        XCTAssertEqual(rect.x, 118, "10 mm at the sides, also when Fill was chosen before")
        XCTAssertEqual(postcard.width - rect.x - rect.width, 118)
        XCTAssertEqual(Double(rect.height) / Double(rect.width), 1.5, accuracy: 0.002)
        XCTAssertLessThanOrEqual(abs(rect.y - (postcard.height - rect.y - rect.height)), 1, "in the middle")
        XCTAssertGreaterThanOrEqual(rect.y, 118)

        let result = margin.result(photo: CGSize(width: 4000, height: 6000), on: postcard)
        XCTAssertEqual(result.width, 80, accuracy: 0.1)
        XCTAssertEqual(result.height, 120, accuracy: 0.1)
        XCTAssertEqual(result.sides, 10, accuracy: 0.1)
        XCTAssertEqual(result.above, 14, accuracy: 0.1)
        XCTAssertEqual(result.below, 14, accuracy: 0.1)
    }

    /// More white below is below the photo as it is looked at: a landscape photo is turned with its
    /// top to the left of the sheet, so its taller margin is at the right.
    func testTheTallerMarginIsBelowThePhoto() throws {
        let margin = PhotoMargin(millimetres: 10, extraBelow: 8)
        let upright = printed(try PrintRaster.render(photo(400, 500), area: postcard, fit: .fit, margin: margin))
        XCTAssertEqual(postcard.height - upright.y - upright.height - upright.y, dots(8), accuracy: 1)
        XCTAssertLessThanOrEqual(abs(postcard.width - 2 * upright.x - upright.width), 1)

        let turned = try PrintRaster.render(photo(600, 400), area: postcard, fit: .fit, margin: margin)
        let rect = printed(turned)
        XCTAssertGreaterThan(rect.height, rect.width, "turned to lie like the paper")
        XCTAssertEqual(postcard.width - rect.x - rect.width - rect.x, dots(8), accuracy: 1)
        XCTAssertLessThanOrEqual(abs(postcard.height - 2 * rect.y - rect.height), 1)
        XCTAssertEqual(Int(turned.pixels[((rect.y + rect.height / 2) * turned.width + rect.x + 5) * 4]), 200, accuracy: 1, "the top of the photo is at the left")

        let result = margin.result(photo: CGSize(width: 600, height: 400), on: postcard)
        XCTAssertGreaterThan(result.width, result.height)
        XCTAssertEqual(result.below - result.above, 8, accuracy: 0.1)
    }

    /// The white the printer leaves on the Postcard with a border is part of the margin.
    func testOnThePostcardWithABorderTheMarginIsCountedFromThePaper() {
        let margin = PhotoMargin(millimetres: 10, extraBelow: 0), size = CGSize(width: 1000, height: 1500)
        for area in [SheetPaper.withBorder.area, SheetPaper.sentWithBorder] {
            let result = margin.result(photo: size, on: area)
            XCTAssertEqual(result.sides, 10, accuracy: 0.15)
            XCTAssertEqual(result.width, 80, accuracy: 0.2)
        }
        // Narrower than the printer's own border: that is what is left.
        let thin = PhotoMargin(millimetres: 2, extraBelow: 0).window(in: SheetPaper.withBorder.area, turned: false)
        XCTAssertEqual(thin, PrintRaster.PixelRect(x: 0, y: 0, width: 1112, height: 1646))
    }

    /// On the borderless Postcard the margin is laid out on the paper: the bleed around it is white.
    func testTheBorderlessRasterKeepsTheMargin() throws {
        let margin = PhotoMargin(millimetres: 10, extraBelow: 5), borderless = BorderlessRaster.postcard
        let plain = try PrintRaster.render(photo(400, 600), area: postcard, fit: .fit, margin: margin)
        let raster = try PrintRaster.render(photo(400, 600), area: postcard, fit: .fit, margin: margin, borderless: borderless)
        XCTAssertTrue(borderless.isRaster(raster))
        XCTAssertEqual(borderless.onPaper(raster), plain)
        XCTAssertEqual(printed(raster), borderless.placed(printed(plain)))
    }

    /// A photo with a frame, or with others on its sheet, has no margin of its own.
    func testOnlyOnePlainPhotoPerSheetHasTheMargin() {
        var spacing = PrintRaster.Spacing.standard
        spacing.margin = PhotoMargin(millimetres: 20, extraBelow: 0)
        for layout in [SheetLayout.two, .three, .four] {
            XCTAssertEqual(PrintRaster.cells(for: layout, width: 1181, height: 1748, spacing: spacing),
                           PrintRaster.cells(for: layout, width: 1181, height: 1748))
        }
        let size = CGSize(width: 1000, height: 1500)
        func width(_ layout: SheetLayout, _ style: SheetStyle, _ spacing: PrintRaster.Spacing) -> Int {
            PrintResolution.placedWidth(photo: size, layout: layout, fit: .fill, style: style, spacing: spacing)
        }
        XCTAssertEqual(width(.one, .plain, spacing), 1181 - 2 * 236)
        XCTAssertEqual(width(.four, .plain, spacing), width(.four, .plain, .standard))
        XCTAssertEqual(width(.one, .film, spacing), width(.one, .film, .standard))
    }
}
