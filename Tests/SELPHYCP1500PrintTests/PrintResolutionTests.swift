import CoreGraphics
import XCTest
@testable import SELPHYCP1500Print

/// The resolution warning (1.3): a photo's pixels per inch on the place the print gives it.
final class PrintResolutionTests: XCTestCase {
    private let standard = PrintRaster.Spacing.standard

    private func ppi(_ width: CGFloat, _ height: CGFloat, _ layout: SheetLayout, fit: PrintFit = .fit, style: SheetStyle = .plain,
                     spacing: PrintRaster.Spacing = .standard) -> Double {
        PrintResolution.ppi(photo: CGSize(width: width, height: height), layout: layout, fit: fit, style: style, spacing: spacing)
    }

    func testAPhotoOfThePlacesSizePrintsDotForDot() {
        XCTAssertEqual(ppi(1181, 1748, .one), 300, accuracy: 0.01)
        XCTAssertEqual(ppi(1748, 1181, .one), 300, accuracy: 0.01, "a landscape photo is turned, the same dots")
        let cell = PrintRaster.cells(for: .four, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)[0]
        XCTAssertEqual(ppi(CGFloat(cell.width), CGFloat(cell.height), .four), 300, accuracy: 0.01)
        XCTAssertEqual(ppi(CGFloat(cell.height), CGFloat(cell.width), .four), 300, accuracy: 0.01)
    }

    func testASmallPhotoIsMarkedAndALargeOneIsNot() {
        let half = ppi(590, 874, .one)
        XCTAssertEqual(half, 150, accuracy: 0.5)
        XCTAssertTrue(PrintResolution.isLow(half))
        XCTAssertFalse(PrintResolution.isLow(ppi(4032, 3024, .one)), "a phone photo is reduced")
        XCTAssertGreaterThan(ppi(4032, 3024, .one), 300)
        // The same photo is fine alone and marked four to a sheet only if it is small enough.
        XCTAssertFalse(PrintResolution.isLow(ppi(800, 1200, .four)))
        XCTAssertTrue(PrintResolution.isLow(ppi(300, 450, .four)))
        XCTAssertEqual(PrintResolution.lowPPI, 200)
    }

    func testFillEnlargesASinglePhotoAndFitDoesNot() {
        // A 3:2 photo on the 100 x 148 mm sheet: Fill covers the sheet, so it is a little larger.
        let fit = ppi(1748, 1165, .one, fit: .fit), fill = ppi(1748, 1165, .one, fit: .fill)
        XCTAssertEqual(fit, 300, accuracy: 0.01)
        XCTAssertLessThan(fill, fit)
        XCTAssertEqual(fill, 300 * 1165 / 1181, accuracy: 0.5)
        XCTAssertEqual(ppi(600, 400, .four, fit: .fill), ppi(600, 400, .four, fit: .fit), "several photos are always fitted")
    }

    /// Two panoramas share the sheet side by side: 1496 dots long, where they were 1133; next to a 3:2 photo, as before.
    func testThePlaceOfAPanoramaDependsOnItsSheet() {
        let xpan = CGSize(width: 2700, height: 1000), sheet = PrintResolution.postcard
        XCTAssertEqual(ppi(2700, 1000, .two), 300 * 2700 / 1496, accuracy: 0.5)
        let cell = PrintRaster.cells(for: .two, photos: [xpan, CGSize(width: 1500, height: 1000)], width: sheet.width, height: sheet.height,
                                     decoration: SheetDecoration())[1]
        XCTAssertEqual(PrintResolution.ppi(photo: xpan, layout: .two, fit: .fit, style: .plain, spacing: standard, cell: cell), 300 * 2700 / 1133, accuracy: 0.5)
    }

    func testAFrameOrAWiderBorderMakesThePhotoSmaller() {
        XCTAssertGreaterThan(ppi(1000, 1500, .one, style: .stamp), ppi(1000, 1500, .one))
        XCTAssertGreaterThan(ppi(600, 400, .four, style: .polaroid), ppi(600, 400, .four))
        let wide = PrintRaster.Spacing(betweenMillimetres: 10, edgeMillimetres: 10)
        XCTAssertGreaterThan(ppi(600, 400, .four, spacing: wide), ppi(600, 400, .four))
    }

    /// The framed place measured here is the one the print draws (the same function places it).
    func testTheFramedPlaceIsTheOneThePrintDraws() throws {
        let cells = PrintRaster.cells(for: .two, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        for style in [SheetStyle.stampPostmark, .film, .calendar] {
            let painter = SheetPainter(decoration: SheetDecoration(style: style), layout: .two)
            let photo = CGSize(width: 900, height: 600)
            let rect = painter.framedPhotoRect(photo: photo, cell: cells[0])
            XCTAssertEqual(PrintResolution.placedWidth(photo: photo, layout: .two, fit: .fit, style: style, spacing: standard), rect.width, "\(style)")
        }
    }
}
