import XCTest
@testable import SELPHYCP1500Print

/// The white border of a sheet of several photos, chosen between the photos and at the edge (1.2).
final class SheetSpacingTests: XCTestCase {
    private let width = PrintRaster.postcardWidth, height = PrintRaster.postcardHeight

    func testTheStandardSpacingIsTheSheetOfBefore() {
        XCTAssertEqual(PrintRaster.Spacing.standard, PrintRaster.Spacing(between: PrintRaster.sheetGap, edge: PrintRaster.sheetGap))
        XCTAssertEqual(PrintRaster.Spacing(betweenMillimetres: 2, edgeMillimetres: 2), .standard, "2 mm is 24 dots")
    }

    func testMillimetresAreKeptWithinTheirRanges() {
        let low = PrintRaster.Spacing(betweenMillimetres: -3, edgeMillimetres: 0)
        XCTAssertEqual(low.between, 0)
        XCTAssertEqual(low.edge, 24, "never less than 2 mm at the edge (borderless trim)")
        let high = PrintRaster.Spacing(betweenMillimetres: 40, edgeMillimetres: 40)
        XCTAssertEqual(high.between, 118, "10 mm")
        XCTAssertEqual(high.edge, 118)
        XCTAssertEqual(PrintRaster.Spacing(betweenMillimetres: 0.5, edgeMillimetres: 4.5).between, 6)
    }

    /// Each gap as chosen: the edge at least `edge` from every side, the photos `between` apart
    /// (what does not divide evenly is shared out at the edge), and the parts as large as that leaves.
    func testCellsFollowTheChosenBorders() {
        for (between, edge) in [(0, 24), (59, 24), (24, 118), (118, 59)] {
            let spacing = PrintRaster.Spacing(between: between, edge: edge)
            for layout in [SheetLayout.two, .three, .four] {
                let cells = PrintRaster.cells(for: layout, width: width, height: height, spacing: spacing)
                XCTAssertEqual(cells.count, layout.rawValue)
                XCTAssertEqual(Set(cells.map(\.width)).count, 1, "\(layout) \(spacing): equal parts")
                XCTAssertEqual(Set(cells.map(\.height)).count, 1)
                for cell in cells {
                    XCTAssertGreaterThanOrEqual(cell.x, edge, "\(layout) \(spacing)")
                    XCTAssertGreaterThanOrEqual(cell.y, edge)
                    XCTAssertLessThanOrEqual(cell.x + cell.width, width - edge)
                    XCTAssertLessThanOrEqual(cell.y + cell.height, height - edge)
                }
                XCTAssertLessThanOrEqual(cells.map(\.x).min()! - edge, 1, "\(layout) \(spacing): no more than rounding at the edge")
                XCTAssertLessThanOrEqual(cells.map(\.y).min()! - edge, 1)
                for a in cells {
                    for b in cells where b.y == a.y && b.x > a.x {
                        XCTAssertEqual(b.x - (a.x + a.width), between, "\(layout) \(spacing): side by side")
                    }
                    if let b = cells.filter({ $0.x == a.x && $0.y > a.y }).min(by: { $0.y < $1.y }) {
                        XCTAssertEqual(b.y - (a.y + a.height), between, "\(layout) \(spacing): one above the other")
                    }
                }
            }
        }
    }

    /// A wider border only makes the photos smaller: the sheet follows the cells, each photo whole.
    func testTheSheetUsesTheChosenBorders() throws {
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: width, height: height)
        let spacing = PrintRaster.Spacing(between: 0, edge: 118)
        let cells = PrintRaster.cells(for: .two, width: width, height: height, spacing: spacing)
        // A photo of exactly the part's size fills it.
        let photo = PrintRaster.Bitmap(width: cells[0].width, height: cells[0].height,
                                       pixels: [UInt8](repeating: 40, count: cells[0].width * cells[0].height * 4))
        let sheet = try PrintRaster.renderSheet(places: [photo, photo], layout: .two, area: area, spacing: spacing)
        func rgb(_ x: Int, _ y: Int) -> [UInt8] { let i = (y * sheet.width + x) * 4; return Array(sheet.pixels[i..<i + 3]) }
        XCTAssertEqual(rgb(60, height / 2), [255, 255, 255], "white at the edge")
        XCTAssertEqual(rgb(width / 2, cells[0].y + cells[0].height - 1), [40, 40, 40], "photos touch with no border between")
        XCTAssertEqual(rgb(width / 2, cells[1].y), [40, 40, 40])
        let decorated = try PrintRaster.renderDecorated(places: [photo, photo], layout: .two, area: area, fit: .fit,
                                                        decoration: SheetDecoration(spacing: spacing))
        XCTAssertEqual(decorated.pixels, sheet.pixels, "a plain sheet is the same whichever way it is made")
    }
}
