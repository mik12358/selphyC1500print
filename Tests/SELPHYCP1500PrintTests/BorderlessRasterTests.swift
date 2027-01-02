import AppKit
import ImageIO
import XCTest
@testable import SELPHYCP1500Print

/// The borderless Postcard of the SELPHY goes out at the size of the printer's own raster (1248 x 1872),
/// so that the printer does not scale it: what stays on the paper is the sheet as laid out, dot for dot.
final class BorderlessRasterTests: XCTestCase {
    private let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
    private let borderless = BorderlessRaster.postcard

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

    func testOnlyTheBorderlessPostcardOfTheSELPHYHasItsOwnRaster() {
        XCTAssertEqual(BorderlessRaster.on(printer: "Canon SELPHY CP1500", paper: "Postcard.Fullbleed", area: area), .postcard)
        XCTAssertEqual(BorderlessRaster.on(printer: "Canon SELPHY CP1500", paper: "Postcard-fullbleed", area: area), .postcard)
        XCTAssertNil(BorderlessRaster.on(printer: "Canon SELPHY CP1500", paper: "Postcard", area: area))
        XCTAssertNil(BorderlessRaster.on(printer: "Canon SELPHY CP1500", paper: "54x86mm.Fullbleed", area: area))
        XCTAssertNil(BorderlessRaster.on(printer: "Another printer", paper: "Postcard.Fullbleed", area: area))
        let smaller = PrintRaster.PixelRect(x: 30, y: 44, width: 1121, height: 1660)
        XCTAssertNil(BorderlessRaster.on(printer: "Canon SELPHY CP1500", paper: "Postcard.Fullbleed", area: smaller))
        // The paper lies inside the raster, with a bleed of at least 2 mm on every side.
        XCTAssertEqual([borderless.width, borderless.height], [1248, 1872])
        XCTAssertGreaterThanOrEqual(min(borderless.left, borderless.top), 24)
        XCTAssertGreaterThanOrEqual(min(borderless.width - borderless.left - area.width, borderless.height - borderless.top - area.height), 24)
        XCTAssertEqual(borderless.placed(borderless.area), PrintRaster.PixelRect(x: 0, y: 0, width: 1248, height: 1872))
    }

    /// The owner's sheet: four photos, 4 mm between them, 2 mm at the edge.
    func testTheWhiteBordersComeOutAsChosen() throws {
        let spacing = PrintRaster.Spacing(betweenMillimetres: 4, edgeMillimetres: 2)
        for layout in [SheetLayout.two, .three, .four] {
            let cells = PrintRaster.cells(for: layout, width: area.width, height: area.height, spacing: spacing)
            let photo = flat(width: cells[0].width, height: cells[0].height)
            let sent = try PrintRaster.renderSheet(lazy: cells.map { _ in { photo } }, sizes: PrintRaster.sizes(of: cells.map { _ in photo }), layout: layout, area: area, spacing: spacing,
                                                   borderless: borderless)
            XCTAssertTrue(borderless.isRaster(sent))
            let after = borderless.onPaper(sent)
            let across = runs(after, row: 400), along = runs(after, column: 300)
            let columns = cells.filter { $0.y == cells[0].y }, rows = cells.filter { $0.x == cells[0].x }
            XCTAssertEqual(across.count, columns.count, "\(layout)")
            XCTAssertEqual(along.count, rows.count, "\(layout)")
            for (run, cell) in zip(across, columns) {
                XCTAssertEqual(run, cell.x...(cell.x + cell.width - 1), "\(layout)")
            }
            for (run, cell) in zip(along, rows) {
                XCTAssertEqual(run, cell.y...(cell.y + cell.height - 1), "\(layout)")
            }
        }
    }

    /// One photo (fitted, filled, turned, its crop moved) and framed sheets come out as laid out, dot for dot:
    /// nothing of the photo is cropped or resampled for the bleed.
    func testThePrintIsTheSheetAsLaidOut() throws {
        for (width, height) in [(900, 1350), (1350, 900), (1000, 1000)] {
            let photo = gradient(width: width, height: height)
            for (fit, position) in [(PrintFit.fit, CropPosition.centre), (.fill, .centre), (.fill, CropPosition(x: 0, y: 1))] {
                let laidOut = try PrintRaster.render(photo, area: area, fit: fit, position: position)
                let sent = try PrintRaster.render(photo, area: area, fit: fit, position: position, borderless: borderless)
                XCTAssertTrue(borderless.isRaster(sent))
                XCTAssertTrue(borderless.onPaper(sent) == laidOut, "\(width)x\(height) \(fit) \(position)")
            }
            for (layout, style) in [(SheetLayout.one, SheetStyle.polaroid), (.one, .film), (.two, .stamp), (.four, .calendar), (.four, .candyCane)] {
                let places: [PrintRaster.PlaceSource?] = (0..<layout.rawValue).map { _ in { photo } }
                let decoration = SheetDecoration(style: style)
                let laidOut = try PrintRaster.renderDecorated(lazy: places, sizes: PrintRaster.sizes(of: places.map { _ in photo }), layout: layout, area: area, fit: .fit, decoration: decoration)
                let sent = try PrintRaster.renderDecorated(lazy: places, sizes: PrintRaster.sizes(of: places.map { _ in photo }), layout: layout, area: area, fit: .fit, decoration: decoration,
                                                           borderless: borderless)
                XCTAssertTrue(borderless.isRaster(sent))
                XCTAssertTrue(borderless.onPaper(sent) == laidOut, "\(width)x\(height) \(layout) \(style)")
            }
        }
    }

    /// *Fill the paper* leaves no white where the paper may shift; a white margin stays white.
    func testTheBleedContinuesTheEdgeOfTheSheet() throws {
        let filled = try PrintRaster.render(flat(width: 1000, height: 1000), area: area, fit: .fill, borderless: borderless)
        XCTAssertFalse(stride(from: 0, to: filled.pixels.count, by: 4).contains { filled.pixels[$0] > 42 })
        let fitted = try PrintRaster.render(flat(width: 1000, height: 1000), area: area, fit: .fit, borderless: borderless)
        XCTAssertEqual(fitted.pixels[0], 255, "white above a square photo")
        XCTAssertLessThanOrEqual(abs(Int(fitted.pixels[(borderless.height / 2 * borderless.width) * 4]) - 40), 1, "the photo goes on past the side of the paper")
    }

    /// Through the print view: the printer's own raster on the SELPHY's borderless Postcard only, and a
    /// sheet printed again is the same, dot for dot.
    @MainActor
    func testThePrintViewMakesThePrintersOwnRaster() throws {
        let photo = gradient(width: area.width, height: area.height)
        let image = try PrintRaster.image(from: photo)
        let paper = CGSize(width: CGFloat(area.width) / PrintRaster.pixelsPerPoint, height: CGFloat(area.height) / PrintRaster.pixelsPerPoint)
        let whole = CGRect(origin: .zero, size: paper)
        let selphy = PrintChoice(printer: "Canon SELPHY CP1500", paper: "Postcard.Fullbleed")
        let view = PrintImageView(places: [image], layout: .one, fit: .fit, size: paper)
        XCTAssertTrue(view.prepareRaster(paper: paper, imageable: whole, choice: selphy))
        let sent = try XCTUnwrap(view.raster)
        XCTAssertEqual(sent.borderless, .postcard)
        XCTAssertEqual(sent.area, borderless.area)
        XCTAssertTrue(sent.bitmap == borderless.withBleed(photo))
        XCTAssertTrue(borderless.onPaper(sent.bitmap) == photo, "dot for dot")
        XCTAssertTrue(view.prepareRaster(paper: paper, imageable: whole, choice: PrintChoice(printer: "Another", paper: "Postcard.Fullbleed")))
        XCTAssertNil(view.raster?.borderless, "made again for another printer")
        XCTAssertTrue(view.raster?.bitmap == photo)

        let again = PrintImageView(places: [sent.image], layout: .one, fit: .fit, size: paper, isStoredSheet: true)
        XCTAssertTrue(again.prepareRaster(paper: paper, imageable: whole, choice: selphy))
        XCTAssertTrue(again.raster?.bitmap == sent.bitmap, "the same dots go to the printer again")
        XCTAssertTrue(again.prepareRaster(paper: paper, imageable: whole, choice: PrintChoice(printer: "Another", paper: "Postcard.Fullbleed")))
        XCTAssertTrue(again.raster?.bitmap == photo, "on another printer, the part on the paper")
    }

    /// What the print dialog previews, and a PDF holds: the sheet as laid out, the bleed outside the page.
    @MainActor
    func testThePageShowsThePaperOnly() throws {
        let photo = gradient(width: area.width, height: area.height)
        let sent = borderless.withBleed(photo)
        var page = [UInt8](repeating: 0, count: area.width * area.height * 4)
        try page.withUnsafeMutableBytes { raw in
            let context = try XCTUnwrap(CGContext(
                data: raw.baseAddress, width: area.width, height: area.height, bitsPerComponent: 8, bytesPerRow: area.width * 4,
                space: PrintRaster.outputSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.interpolationQuality = .none
            context.scaleBy(x: PrintRaster.pixelsPerPoint, y: PrintRaster.pixelsPerPoint)
            let paper = CGSize(width: CGFloat(area.width) / PrintRaster.pixelsPerPoint, height: CGFloat(area.height) / PrintRaster.pixelsPerPoint)
            context.draw(try PrintRaster.image(from: sent), in: PrintRaster.pointRect(of: borderless.area, paper: paper))
        }
        let differing = stride(from: 0, to: page.count, by: 4).count { page[$0] != photo.pixels[$0] || page[$0 + 1] != photo.pixels[$0 + 1] }
        XCTAssertEqual(differing, 0)
    }

    /// A sheet kept by a version up to 2.0.1, made for the printer to enlarge: the app enlarges it to the
    /// same place. Such a sheet had a point of the paper (x, y) at ((x + 38) * 1181 / 1263, (y + 59) * 1748 / 1879).
    func testASheetOfAnEarlierVersionComesOutWhereItDid() throws {
        var old = PrintRaster.Bitmap(white: area.width, area.height)
        old.paste(flat(width: 562, height: 745), x: 309, y: 427)
        let made = try PrintImageView.makeRaster(stored: old, area: area, borderless: borderless)
        XCTAssertTrue(borderless.isRaster(made))
        let paper = borderless.onPaper(made)
        let across = try XCTUnwrap(runs(paper, row: 800).first), along = try XCTUnwrap(runs(paper, column: 590).first)
        XCTAssertLessThanOrEqual(abs(across.lowerBound - 292), 1)
        XCTAssertLessThanOrEqual(abs(across.upperBound - 892), 1)
        XCTAssertLessThanOrEqual(abs(along.lowerBound - 400), 1)
        XCTAssertLessThanOrEqual(abs(along.upperBound - 1200), 1)
    }

    /// The JPEG sent: of the kind tried on paper (1248 x 1872, baseline, 4:4:4, 300 dpi), and the dots in it.
    func testTheJPEGHoldsTheSheetDotForDot() throws {
        // Lines one dot wide and a smooth picture: what subsampling or resampling would spoil first.
        var sheet = gradient(width: borderless.width, height: borderless.height)
        for y in 0..<900 {
            for x in 0..<sheet.width {
                let i = (y * sheet.width + x) * 4, dark = (y < 450 ? x : y) % 2 == 0
                sheet.pixels[i] = dark ? 0 : 255
                sheet.pixels[i + 1] = dark ? 0 : 255
                sheet.pixels[i + 2] = dark ? 0 : 255
            }
        }
        let data = try PrintRaster.jpeg(from: sheet)
        let format = try XCTUnwrap(JPEGFormat(data))
        XCTAssertEqual(format, .triedOnPaper)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let back = try PrintRaster.bitmap(from: image.copy(colorSpace: PrintRaster.outputSpace) ?? image)
        XCTAssertEqual([back.width, back.height], [sheet.width, sheet.height])
        var largest = 0, sum = 0
        for i in sheet.pixels.indices {
            let difference = abs(Int(sheet.pixels[i]) - Int(back.pixels[i]))
            largest = max(largest, difference)
            sum += difference
        }
        let mean = Double(sum) / Double(sheet.width * sheet.height * 3)
        diagnostic(String(format: "JPEG penalty (borderless sheet): mean %.3f, largest %d of 255, %d bytes", mean, largest, data.count))
        // Measured on CI (macOS 27): mean 0.29, largest 6.
        XCTAssertLessThanOrEqual(largest, 8)
        XCTAssertLessThan(mean, 0.6)
        XCTAssertNil(PrintRaster.plainJPEG(Data("not a JPEG".utf8)))
    }
}

/// What a JPEG's own header says of it.
struct JPEGFormat: Equatable {
    var width: Int, height: Int
    var isBaseline: Bool
    /// The sampling of each component: 0x11 each is one colour value per dot.
    var sampling: [UInt8]
    /// The JFIF density, dots per inch.
    var dpi: Int
    /// The headers and metadata blocks.
    var applicationSegments: [UInt8]

    /// The sheet the owner printed and scanned on 2026-12-25: dot for dot on the paper.
    static let triedOnPaper = JPEGFormat(width: 1248, height: 1872, isBaseline: true, sampling: [0x11, 0x11, 0x11], dpi: 300,
                                         applicationSegments: [0xE0])

    init(width: Int, height: Int, isBaseline: Bool, sampling: [UInt8], dpi: Int, applicationSegments: [UInt8]) {
        (self.width, self.height, self.isBaseline) = (width, height, isBaseline)
        (self.sampling, self.dpi, self.applicationSegments) = (sampling, dpi, applicationSegments)
    }

    init?(_ data: Data) {
        self.init(width: 0, height: 0, isBaseline: false, sampling: [], dpi: 0, applicationSegments: [])
        let bytes = [UInt8](data)
        func word(_ i: Int) -> Int { Int(bytes[i]) << 8 + Int(bytes[i + 1]) }
        var index = 2
        while index + 4 < bytes.count, bytes[index] == 0xFF, bytes[index + 1] != 0xDA {
            let marker = bytes[index + 1]
            if marker == 0xE0, bytes[index + 11] == 1 { dpi = word(index + 12) }
            if (0xE0...0xEF).contains(marker) { applicationSegments.append(marker) }
            if (0xC0...0xC2).contains(marker) {
                isBaseline = marker == 0xC0
                (height, width) = (word(index + 5), word(index + 7))
                sampling = (0..<Int(bytes[index + 9])).map { bytes[index + 11 + 3 * $0] }
            }
            index += 2 + word(index + 2)
        }
        guard width > 0 else { return nil }
    }
}
