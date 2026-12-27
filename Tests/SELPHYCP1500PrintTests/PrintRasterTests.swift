import Accelerate
import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import SELPHYCP1500Print

/// The picture as the SELPHY receives it (PrintRaster) and the print job built from it: the
/// printer's description (AirPrint attributes of the owner's CP1500: 300 dpi only, 8-bit sRGB
/// raster, Postcard 100 x 148 mm with and without border) is the reference for these numbers.
@MainActor
final class PrintRasterTests: XCTestCase {
    /// The Postcard as the printer describes it, in points.
    private let postcard = CGSize(width: 283.4646, height: 419.5276)

    private func noise(width: Int, height: Int, seed: UInt64 = 7) -> PrintRaster.Bitmap {
        var generator = SeededGenerator(seed: seed)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in pixels.indices where index % 4 != 3 { pixels[index] = UInt8.random(in: 0...255, using: &generator) }
        return PrintRaster.Bitmap(width: width, height: height, pixels: pixels)
    }

    private func flat(width: Int, height: Int, _ rgb: [UInt8]) -> PrintRaster.Bitmap {
        PrintRaster.Bitmap(width: width, height: height, pixels: Array((0..<(width * height)).map { _ in rgb + [255] }.joined()))
    }

    private func rgb(_ bitmap: PrintRaster.Bitmap, x: Int, y: Int) -> [UInt8] {
        let i = (y * bitmap.width + x) * 4
        return Array(bitmap.pixels[i..<(i + 3)])
    }

    // MARK: Geometry

    func testTheBorderlessPostcardIs1181By1748Dots() {
        let area = PrintRaster.printableArea(paper: postcard, imageable: CGRect(origin: .zero, size: postcard))
        XCTAssertEqual(area, PrintRaster.PixelRect(x: 0, y: 0, width: 1181, height: 1748))
        XCTAssertEqual([area.width, area.height], [PrintRaster.postcardWidth, PrintRaster.postcardHeight])
        XCTAssertEqual([area.width, area.height], [ValidationChart.designWidth, ValidationChart.designHeight],
                       "the chart is made at the printer's own size")
    }

    func testTheBorderedPostcardKeepsToWholeDotsInsideItsMargins() {
        // ImageableArea Postcard: "7.0866 10.4882 276.3780 409.0394" (2.5 mm sides, 3.7 mm top and bottom).
        let imageable = CGRect(x: 7.0866, y: 10.4882, width: 276.3780 - 7.0866, height: 409.0394 - 10.4882)
        let area = PrintRaster.printableArea(paper: postcard, imageable: imageable)
        XCTAssertEqual(area, PrintRaster.PixelRect(x: 30, y: 44, width: 1121, height: 1660))
        let points = PrintRaster.pointRect(of: area, paper: postcard)
        XCTAssertTrue(imageable.insetBy(dx: -0.001, dy: -0.001).contains(points), "never outside the printable area")
    }

    func testTheRasterIsPlacedFromTheTopLeftCornerOfTheSheet() {
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: 1181, height: 1748)
        let points = PrintRaster.pointRect(of: area, paper: postcard)
        XCTAssertEqual(points.minX, 0)
        XCTAssertEqual(points.maxY, postcard.height, accuracy: 1e-9, "the top row is the sheet's top row")
        XCTAssertEqual(points.width, 1181 * 72 / 300, accuracy: 1e-9, "one pixel per printer dot")
    }

    // MARK: Pixels

    func testAPictureOfThePrintersSizeIsSentUnchanged() throws {
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: 1181, height: 1748)
        let source = noise(width: 1181, height: 1748)
        for fit in PrintFit.allCases {
            XCTAssertEqual(try PrintRaster.render(source, area: area, fit: fit), source, "\(fit): dot for dot")
        }
    }

    func testALandscapePictureIsTurnedLosslessly() throws {
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: 1181, height: 1748)
        let source = noise(width: 1748, height: 1181)
        let printed = try PrintRaster.render(source, area: area, fit: .fit)
        XCTAssertEqual(printed, PrintRaster.turned(source), "a quarter turn, no resampling")
        // Counter-clockwise: the top-left corner goes to the bottom-left, the top-right to the top-left.
        XCTAssertEqual(rgb(printed, x: 0, y: 1747), rgb(source, x: 0, y: 0))
        XCTAssertEqual(rgb(printed, x: 0, y: 0), rgb(source, x: 1747, y: 0))
        XCTAssertEqual(rgb(printed, x: 1180, y: 1747), rgb(source, x: 0, y: 1180))
    }

    func testResamplingKeepsFlatColoursExactlyUpToTheEdges() throws {
        let source = flat(width: 300, height: 200, [200, 40, 90])
        for (w, h) in [(1181, 787), (97, 64)] {
            let scaled = try PrintRaster.resampled(source, width: w, height: h)
            for (x, y) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1), (w / 2, h / 2)] {
                XCTAssertEqual(rgb(scaled, x: x, y: y), [200, 40, 90], "\(w)x\(h) at \(x),\(y)")
            }
        }
    }

    func testResamplingAveragesLightNotNumbers() throws {
        // Alternate black and white columns halved: the light average is 50 %, which is 188 in
        // sRGB; averaging the numbers would give 128 (a darker, wrong grey).
        var source = PrintRaster.Bitmap(white: 64, 16)
        for y in 0..<16 { for x in stride(from: 0, to: 64, by: 2) { for c in 0..<3 { source.pixels[(y * 64 + x) * 4 + c] = 0 } } }
        let scaled = try PrintRaster.resampled(source, width: 32, height: 8)
        let grey = rgb(scaled, x: 16, y: 4)
        for value in grey { XCTAssertEqual(Double(value), 188, accuracy: 4) }
    }

    func testAnSRGBPictureIsReadWithoutConversionAndAnotherIsConverted() throws {
        let source = noise(width: 64, height: 32)
        let tagged = try PrintRaster.image(from: source, space: CGColorSpace(name: CGColorSpace.sRGB)!)
        XCTAssertEqual(try PrintRaster.bitmap(from: tagged), source, "sRGB values are kept as they are")
        let p3 = try PrintRaster.image(from: source, space: CGColorSpace(name: CGColorSpace.displayP3)!)
        XCTAssertNotEqual(try PrintRaster.bitmap(from: p3), source, "Display P3 values are converted to sRGB")
    }

    // MARK: Several photos per sheet

    func testTheSheetIsSharedInEqualPartsWithWhiteBorders() {
        let width = PrintRaster.postcardWidth, height = PrintRaster.postcardHeight, gap = PrintRaster.sheetGap
        for layout in [SheetLayout.two, .four] {
            let cells = PrintRaster.cells(for: layout, width: width, height: height)
            XCTAssertEqual(cells.count, layout.rawValue)
            XCTAssertEqual(Set(cells.map(\.width)).count, 1, "\(layout): equal parts")
            XCTAssertEqual(Set(cells.map(\.height)).count, 1)
            for cell in cells {
                XCTAssertGreaterThanOrEqual(cell.x, gap, "\(layout): a white border at the edge of the sheet")
                XCTAssertGreaterThanOrEqual(cell.y, gap)
                XCTAssertLessThanOrEqual(cell.x + cell.width, width - gap)
                XCTAssertLessThanOrEqual(cell.y + cell.height, height - gap)
            }
            for (a, b) in zip(cells, cells.dropFirst()) where a.y == b.y {
                XCTAssertGreaterThanOrEqual(b.x - (a.x + a.width), gap, "\(layout): a white border between photos")
            }
        }
        let two = PrintRaster.cells(for: .two, width: width, height: height)
        XCTAssertGreaterThan(two[0].width, two[0].height, "two photos: the portrait sheet split across its long side")
        let four = PrintRaster.cells(for: .four, width: width, height: height)
        XCTAssertLessThan(four[0].width, four[0].height, "four photos: two by two")
    }

    /// Every photo whole: one side fills its part, the other keeps the photo's proportions
    /// (within the rounding to whole dots), centred; nothing outside the parts but white.
    func testPhotosAreNeverCroppedOrStretched() throws {
        let colours: [[UInt8]] = [[200, 30, 30], [30, 160, 40], [40, 60, 200], [220, 200, 40]]
        let sizes = [(1800, 1200), (667, 1000), (1000, 1000), (3000, 1000)]
        let postcard = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        // The geometry on the real sheet, with photos of camera size (arithmetic only)…
        for layout in [SheetLayout.two, .four] {
            let cells = PrintRaster.cells(for: layout, width: postcard.width, height: postcard.height)
            for (index, (size, cell)) in zip(sizes, cells).enumerated() {
                let turn = PrintRaster.needsTurn(width: size.0, height: size.1, area: cell)
                let w = turn ? size.1 : size.0, h = turn ? size.0 : size.1
                let placed = PrintRaster.placedSize(width: w, height: h, area: cell, fit: .fit)
                XCTAssertTrue(placed.width == cell.width || placed.height == cell.height, "\(layout) \(index): one side fills its part")
                XCTAssertLessThanOrEqual(placed.width, cell.width, "never larger than its part (no cropping)")
                XCTAssertLessThanOrEqual(placed.height, cell.height)
                let ratio = Double(placed.width) / Double(placed.height), original = Double(w) / Double(h)
                XCTAssertEqual(ratio, original, accuracy: original / Double(min(placed.width, placed.height)),
                               "\(layout) \(index): proportions kept within one dot")
            }
        }
        // …and the pixels on a sheet a quarter of the size, with smaller photos of the same
        // proportions: the same code, a sixteenth of the work.
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: postcard.width / 4, height: postcard.height / 4)
        for layout in [SheetLayout.two, .four] {
            let sources = zip(colours, sizes).prefix(layout.rawValue).map { flat(width: $0.1.0 / 5, height: $0.1.1 / 5, $0.0) }
            let sheet = try PrintRaster.renderSheet(Array(sources), layout: layout, area: area)
            let cells = PrintRaster.cells(for: layout, width: area.width, height: area.height)
            for (index, cell) in cells.prefix(sources.count).enumerated() {
                XCTAssertEqual(rgb(sheet, x: cell.x + cell.width / 2, y: cell.y + cell.height / 2), colours[index])
            }
            // The borders between and around the parts are white.
            XCTAssertEqual(rgb(sheet, x: 5, y: 5), [255, 255, 255])
            let first = cells[0], second = cells[1]
            if first.y == second.y {
                XCTAssertEqual(rgb(sheet, x: first.x + first.width + PrintRaster.sheetGap / 2, y: first.y + first.height / 2), [255, 255, 255])
            } else {
                XCTAssertEqual(rgb(sheet, x: first.x + first.width / 2, y: first.y + first.height + PrintRaster.sheetGap / 2), [255, 255, 255])
            }
        }
    }

    func testAnEmptyPlaceStaysWhite() throws {
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth / 4, height: PrintRaster.postcardHeight / 4)
        let sheet = try PrintRaster.renderSheet(places: [nil, flat(width: 150, height: 100, [10, 20, 30])], layout: .two, area: area)
        let cells = PrintRaster.cells(for: .two, width: area.width, height: area.height)
        XCTAssertEqual(rgb(sheet, x: cells[0].x + cells[0].width / 2, y: cells[0].y + cells[0].height / 2), [255, 255, 255])
        XCTAssertEqual(rgb(sheet, x: cells[1].x + cells[1].width / 2, y: cells[1].y + cells[1].height / 2), [10, 20, 30])
    }

    func testAShortLastSheetLeavesItsOtherPartsWhite() throws {
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth / 4, height: PrintRaster.postcardHeight / 4)
        let sheet = try PrintRaster.renderSheet([flat(width: 150, height: 100, [10, 20, 30])], layout: .four, area: area)
        let cells = PrintRaster.cells(for: .four, width: area.width, height: area.height)
        XCTAssertEqual(rgb(sheet, x: cells[0].x + cells[0].width / 2, y: cells[0].y + cells[0].height / 2), [10, 20, 30])
        for cell in cells.dropFirst() {
            XCTAssertEqual(rgb(sheet, x: cell.x + cell.width / 2, y: cell.y + cell.height / 2), [255, 255, 255])
        }
    }

    // MARK: The print job

    private func writePNG(_ bitmap: PrintRaster.Bitmap) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-raster-\(UUID().uuidString).png")
        let image = try PrintRaster.image(from: bitmap, space: CGColorSpace(name: CGColorSpace.sRGB)!)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    /// Prints a sheet to a PDF file, the document macOS hands to the printer's filter, and renders
    /// it at 300 dpi into the printer's colour space as the filter does: every dot must be the
    /// picture's own value. This is the part of the route that can be checked without a printer.
    func testThePrintJobCarriesThePictureDotForDot() throws {
        let source = noise(width: 1181, height: 1748, seed: 21)
        let file = try writePNG(source)
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-job-\(UUID().uuidString).pdf")
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: pdf)
        }
        let info = PrintService.defaultPrintInfo()
        info.paperSize = postcard
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = pdf
        let operation = try PrintService.makeOperation(for: file, fit: .fit, printInfo: info, showsPanel: false)
        operation.showsProgressPanel = false
        XCTAssertTrue(operation.run(), "printing to a PDF file")
        let view = try XCTUnwrap(operation.view as? PrintImageView)
        let raster = try XCTUnwrap(view.raster)

        let document = try XCTUnwrap(CGPDFDocument(pdf as CFURL))
        XCTAssertEqual(document.numberOfPages, 1)
        let page = try XCTUnwrap(document.page(at: 1))
        let paper = page.getBoxRect(.mediaBox).size
        XCTAssertEqual(paper.width, postcard.width, accuracy: 0.01)
        XCTAssertEqual(paper.height, postcard.height, accuracy: 0.01)
        let k = PrintRaster.pixelsPerPoint
        let width = Int((paper.width * k).rounded(.up)), height = Int((paper.height * k).rounded(.up))
        var dots = [UInt8](repeating: 255, count: width * height * 4)
        try dots.withUnsafeMutableBytes { raw in
            let context = try XCTUnwrap(CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: PrintRaster.outputSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .none
            // The printer's rows start at the top of the sheet.
            context.translateBy(x: 0, y: CGFloat(height) - paper.height * k)
            context.scaleBy(x: k, y: k)
            context.drawPDFPage(page)
        }
        var largest = 0, differing = 0
        let area = raster.area
        for y in 1..<(area.height - 1) {
            for x in 1..<(area.width - 1) {
                let d = ((area.y + y) * width + area.x + x) * 4, s = (y * area.width + x) * 4
                for c in 0..<3 {
                    let difference = abs(Int(dots[d + c]) - Int(raster.bitmap.pixels[s + c]))
                    if difference > 0 { differing += 1 }
                    largest = max(largest, difference)
                }
            }
        }
        if area == PrintRaster.PixelRect(x: 0, y: 0, width: 1181, height: 1748) {
            XCTAssertEqual(raster.bitmap, source, "the sheet's own size: the raster is the picture")
        }
        XCTAssertEqual(largest, 0, "\(differing) values differ: the job resamples or converts the picture")
    }

    // MARK: In parallel, the same dots

    func testPartsInParallelCoverEveryStepOnce() {
        for (count, parts) in [(0, 4), (1, 4), (7, 3), (8, 8), (1000, 7), (5, 1)] {
            var steps = [Int](repeating: 0, count: count)
            steps.withUnsafeMutableBufferPointer { buffer in
                nonisolated(unsafe) let steps = buffer
                PrintRaster.inParallel(count, parts: parts) { for index in $0 { steps[index] += 1 } }
            }
            XCTAssertEqual(steps, [Int](repeating: 1, count: count), "\(count) in \(parts)")
        }
    }

    /// The resampling as it was up to 2.0.4, one value after the other.
    private func resampledInSeries(_ bitmap: PrintRaster.Bitmap, width: Int, height: Int) throws -> PrintRaster.Bitmap {
        var out = [UInt8](repeating: 255, count: width * height * 4)
        for channel in 0..<3 {
            var plane = (0..<bitmap.width * bitmap.height).map { PrintRaster.toLinear[Int(bitmap.pixels[$0 * 4 + channel])] }
            var scaled = [Float](repeating: 0, count: width * height)
            let status = plane.withUnsafeMutableBytes { from in
                scaled.withUnsafeMutableBytes { to in
                    var source = vImage_Buffer(data: from.baseAddress, height: vImagePixelCount(bitmap.height),
                                               width: vImagePixelCount(bitmap.width), rowBytes: bitmap.width * 4)
                    var target = vImage_Buffer(data: to.baseAddress, height: vImagePixelCount(height),
                                               width: vImagePixelCount(width), rowBytes: width * 4)
                    return vImageScale_PlanarF(&source, &target, nil, vImage_Flags(kvImageHighQualityResampling))
                }
            }
            XCTAssertEqual(status, kvImageNoError)
            for index in scaled.indices { out[index * 4 + channel] = PrintRaster.toSRGB8(scaled[index]) }
        }
        return PrintRaster.Bitmap(width: width, height: height, pixels: out)
    }

    func testResamplingInParallelGivesTheSameDots() throws {
        for (width, height, targetWidth, targetHeight) in [(901, 607, 1181, 796), (1500, 1100, 543, 398), (3, 2, 40, 27), (640, 1, 100, 1)] {
            let source = noise(width: width, height: height, seed: UInt64(width))
            let what = "\(width)x\(height) -> \(targetWidth)x\(targetHeight)"
            XCTAssertTrue(try PrintRaster.resampled(source, width: targetWidth, height: targetHeight)
                == resampledInSeries(source, width: targetWidth, height: targetHeight), what)
            XCTAssertTrue(try PrintRaster.resampled(source, turningFirst: true, width: targetHeight, height: targetWidth)
                == resampledInSeries(PrintRaster.turned(source), width: targetHeight, height: targetWidth), what + ", turned")
        }
    }

    // MARK: Turned while resampled (1.2)

    func testTurningWhileResamplingGivesTheSameDotsAsTurningFirst() throws {
        for (width, height, targetWidth, targetHeight) in [(90, 60, 40, 61), (37, 23, 23, 37), (64, 48, 120, 160), (50, 30, 30, 50)] {
            var state: UInt64 = UInt64(width * 1000 + height)
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            for index in pixels.indices where index % 4 != 3 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                pixels[index] = UInt8(truncatingIfNeeded: state >> 33)
            }
            let bitmap = PrintRaster.Bitmap(width: width, height: height, pixels: pixels)
            let expected = try PrintRaster.resampled(PrintRaster.turned(bitmap), width: targetWidth, height: targetHeight)
            let made = try PrintRaster.resampled(bitmap, turningFirst: true, width: targetWidth, height: targetHeight)
            XCTAssertEqual(made, expected, "\(width)x\(height) -> \(targetWidth)x\(targetHeight)")
        }
    }
}
