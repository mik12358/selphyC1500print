import AppKit
import XCTest
@testable import SELPHYCP1500Print

/// The SELPHY enlarges a borderless sheet past the paper (owner's print, 2026-12-24): a sheet of
/// photos is made so that what stays on the paper is the sheet as laid out.
final class BorderlessEnlargementTests: XCTestCase {
    private let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
    private let enlargement = BorderlessEnlargement.postcard

    /// What the printer leaves on the paper: the raster brought to the printer's own size, the paper cut out of it.
    private func printed(_ sent: PrintRaster.Bitmap) throws -> PrintRaster.Bitmap {
        let canvas = try PrintRaster.resampled(sent, width: enlargement.canvasWidth, height: enlargement.canvasHeight)
        var paper = PrintRaster.Bitmap(white: area.width, area.height)
        paper.paste(canvas, x: -enlargement.left, y: -enlargement.top)
        return paper
    }

    private func flat(width: Int, height: Int, _ value: UInt8 = 40) -> PrintRaster.Bitmap {
        var pixels = [UInt8](repeating: value, count: width * height * 4)
        for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 }
        return PrintRaster.Bitmap(width: width, height: height, pixels: pixels)
    }

    /// A smooth picture, different in every part.
    private func gradient(width: Int, height: Int) -> PrintRaster.Bitmap {
        var picture = flat(width: width, height: height)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                picture.pixels[i] = UInt8(30 + 180 * x / width)
                picture.pixels[i + 1] = UInt8(30 + 180 * y / height)
                picture.pixels[i + 2] = UInt8(30 + 90 * (x + y) / (width + height))
            }
        }
        return picture
    }

    /// The dark runs of a row (or column) of the sheet: where the photos start and end.
    private func runs(_ sheet: PrintRaster.Bitmap, row: Int? = nil, column: Int? = nil) -> [ClosedRange<Int>] {
        var found: [ClosedRange<Int>] = []
        var start: Int?
        let count = row != nil ? sheet.width : sheet.height
        for i in 0...count {
            let dark = i < count && sheet.pixels[(row.map { $0 * sheet.width + i } ?? (i * sheet.width + column!)) * 4] < 148
            if dark, start == nil { start = i }
            if !dark, let first = start { found.append(first...(i - 1)); start = nil }
        }
        return found
    }

    private func meanDifference(_ a: PrintRaster.Bitmap, _ b: PrintRaster.Bitmap) -> Double {
        var sum = 0
        for i in a.pixels.indices { sum += abs(Int(a.pixels[i]) - Int(b.pixels[i])) }
        return Double(sum) / Double(a.width * a.height * 3)
    }

    func testOnlyTheBorderlessPostcardOfTheSELPHYIsEnlarged() {
        XCTAssertEqual(BorderlessEnlargement.on(printer: "Canon SELPHY CP1500", paper: "Postcard.Fullbleed", area: area), .postcard)
        XCTAssertEqual(BorderlessEnlargement.on(printer: "Canon SELPHY CP1500", paper: "Postcard-fullbleed", area: area), .postcard)
        XCTAssertNil(BorderlessEnlargement.on(printer: "Canon SELPHY CP1500", paper: "Postcard", area: area))
        XCTAssertNil(BorderlessEnlargement.on(printer: "Canon SELPHY CP1500", paper: "54x86mm.Fullbleed", area: area))
        XCTAssertNil(BorderlessEnlargement.on(printer: "Another printer", paper: "Postcard.Fullbleed", area: area))
        let smaller = PrintRaster.PixelRect(x: 30, y: 44, width: 1121, height: 1660)
        XCTAssertNil(BorderlessEnlargement.on(printer: "Canon SELPHY CP1500", paper: "Postcard.Fullbleed", area: smaller))
    }

    /// The owner's sheet: four photos, 4 mm between them, 2 mm at the edge.
    func testTheWhiteBordersComeOutAsChosen() throws {
        let spacing = PrintRaster.Spacing(betweenMillimetres: 4, edgeMillimetres: 2)
        for layout in [SheetLayout.two, .four] {
            let cells = PrintRaster.cells(for: layout, width: area.width, height: area.height, spacing: spacing)
            let photo = flat(width: cells[0].width, height: cells[0].height)
            let make = { (enlargement: BorderlessEnlargement?) in
                try PrintRaster.renderSheet(lazy: cells.map { _ in { photo } }, layout: layout, area: self.area, spacing: spacing,
                                            enlargement: enlargement)
            }
            let before = try printed(make(nil))
            XCTAssertEqual(runs(before, row: 400).first?.lowerBound, 0, "\(layout): sent as laid out, the border at the side is lost")
            let after = try printed(make(enlargement))
            let across = runs(after, row: 400), along = runs(after, column: 300)
            let columns = cells.filter { $0.y == cells[0].y }, rows = cells.filter { $0.x == cells[0].x }
            XCTAssertEqual(across.count, columns.count, "\(layout)")
            XCTAssertEqual(along.count, rows.count, "\(layout)")
            for (run, cell) in zip(across, columns) {
                XCTAssertLessThanOrEqual(abs(run.lowerBound - cell.x), 1, "\(layout)")
                XCTAssertLessThanOrEqual(abs(run.upperBound + 1 - cell.x - cell.width), 1, "\(layout)")
            }
            for (run, cell) in zip(along, rows) {
                XCTAssertLessThanOrEqual(abs(run.lowerBound - cell.y), 1, "\(layout)")
                XCTAssertLessThanOrEqual(abs(run.upperBound + 1 - cell.y - cell.height), 1, "\(layout)")
            }
        }
    }

    /// One photo (fitted, filled, turned, its crop moved) and framed sheets come out as laid out.
    func testThePrintIsTheSheetAsLaidOut() throws {
        for (width, height) in [(900, 1350), (1350, 900), (1000, 1000)] {
            let photo = gradient(width: width, height: height)
            for (fit, position) in [(PrintFit.fit, CropPosition.centre), (.fill, .centre), (.fill, CropPosition(x: 0, y: 1))] {
                let laidOut = try PrintRaster.render(photo, area: area, fit: fit, position: position)
                let sent = try PrintRaster.render(photo, area: area, fit: fit, position: position, enlargement: enlargement)
                XCTAssertEqual([sent.width, sent.height], [area.width, area.height])
                XCTAssertLessThan(meanDifference(try printed(sent), laidOut), 1, "\(width)x\(height) \(fit) \(position)")
            }
            for (layout, style) in [(SheetLayout.one, SheetStyle.polaroid), (.one, .film), (.two, .stamp), (.four, .calendar), (.four, .candyCane)] {
                let places: [PrintRaster.PlaceSource?] = (0..<layout.rawValue).map { _ in { photo } }
                let decoration = SheetDecoration(style: style)
                let laidOut = try PrintRaster.renderDecorated(lazy: places, layout: layout, area: area, fit: .fit, decoration: decoration)
                let sent = try PrintRaster.renderDecorated(lazy: places, layout: layout, area: area, fit: .fit, decoration: decoration,
                                                           enlargement: enlargement)
                XCTAssertLessThan(meanDifference(try printed(sent), laidOut), 3, "\(width)x\(height) \(layout) \(style)")
            }
        }
    }

    /// The photo of a framed place is put back exactly where the frame left it.
    func testThePhotoOfAFramedPlaceIsWhereTheFrameLeavesIt() throws {
        let cells = PrintRaster.cells(for: .four, width: area.width, height: area.height)
        for style in [SheetStyle.stamp, .film, .calendar] {
            for (width, height) in [(300, 200), (200, 300)] {
                let painter = SheetPainter(decoration: SheetDecoration(style: style), layout: .four)
                let photo = flat(width: width, height: height, 137)
                let place = painter.photoPlace(photo: CGSize(width: width, height: height), cell: cells[3])
                let framed = try painter.framedCell(photo: photo, cell: cells[3], texts: SheetTexts(), index: 3)
                for (x, y) in [(place.rect.x, place.rect.y), (place.rect.x + place.rect.width - 1, place.rect.y + place.rect.height - 1)] {
                    let i = ((y - cells[3].y) * framed.width + x - cells[3].x) * 4
                    for channel in 0..<3 { XCTAssertLessThanOrEqual(abs(Int(framed.pixels[i + channel]) - 137), 1, "\(style) \(width)x\(height)") }
                }
            }
        }
    }

    /// *Fill the paper* leaves no white where the paper may shift; a white margin stays white.
    func testTheBleedContinuesTheEdgeOfTheSheet() throws {
        let filled = try PrintRaster.render(flat(width: 1000, height: 1000), area: area, fit: .fill, enlargement: enlargement)
        XCTAssertFalse(stride(from: 0, to: filled.pixels.count, by: 4).contains { filled.pixels[$0] > 42 })
        let fitted = try PrintRaster.render(flat(width: 1000, height: 1000), area: area, fit: .fit, enlargement: enlargement)
        XCTAssertEqual(fitted.pixels[0], 255, "white above a square photo")
        XCTAssertLessThanOrEqual(abs(Int(fitted.pixels[(874 * area.width) * 4]) - 40), 1, "the photo goes on past the side of the paper")
    }

    /// Through the print view: made for the enlargement on the SELPHY's borderless Postcard only,
    /// and a stored sheet or a validation sheet goes out dot for dot.
    @MainActor
    func testThePrintViewCompensatesPhotosAndNotFinishedSheets() throws {
        let photo = gradient(width: area.width, height: area.height)
        let image = try PrintRaster.image(from: photo)
        let paper = CGSize(width: CGFloat(area.width) / PrintRaster.pixelsPerPoint, height: CGFloat(area.height) / PrintRaster.pixelsPerPoint)
        let whole = CGRect(origin: .zero, size: paper)
        let borderless = PrintChoice(printer: "Canon SELPHY CP1500", paper: "Postcard.Fullbleed")
        let view = PrintImageView(places: [image], layout: .one, fit: .fit, size: paper, compensatesEnlargement: true)
        XCTAssertTrue(view.prepareRaster(paper: paper, imageable: whole, choice: borderless))
        XCTAssertEqual(view.raster?.enlargement, .postcard)
        XCTAssertNotEqual(view.raster?.bitmap, photo)
        XCTAssertTrue(view.prepareRaster(paper: paper, imageable: whole, choice: PrintChoice(printer: "Another", paper: "Postcard.Fullbleed")))
        XCTAssertNil(view.raster?.enlargement, "made again for another printer")
        XCTAssertEqual(view.raster?.bitmap, photo)
        let finished = PrintImageView(places: [image], layout: .one, fit: .fit, size: paper)
        XCTAssertTrue(finished.prepareRaster(paper: paper, imageable: whole, choice: borderless))
        XCTAssertEqual(finished.raster?.bitmap, photo, "dot for dot")
    }
}
