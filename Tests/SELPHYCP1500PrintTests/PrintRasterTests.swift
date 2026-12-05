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
}
