import XCTest
import SELPHYColorCore
@testable import SELPHYCP1500Print

/// The frames' colours converted for the printer (1.4), checked against the printer profile's own
/// model: no print is measured here. That the photos stay untouched is checked for every frame in
/// SheetDecorationTests, with these colours on.
final class FrameColoursTests: XCTestCase {
    private func profile() throws -> Data {
        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"] else {
            throw XCTSkip("Set SELPHY_TEST_PRINTER_PROFILE to run real-profile tests.")
        }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    private func make(_ intent: RenderingIntent, _ purpose: FrameColours.Purpose = .print) throws -> FrameColours {
        try FrameColours.make(printerICC: try profile(), intent: intent, blackPointCompensation: true, purpose: purpose)
    }

    private func bitmap(_ colours: [UInt32]) -> PrintRaster.Bitmap {
        PrintRaster.Bitmap(width: colours.count, height: 1,
                           pixels: colours.flatMap { [UInt8($0 >> 16 & 255), UInt8($0 >> 8 & 255), UInt8($0 & 255), 255] })
    }

    private func converted(_ colours: [UInt32], _ frameColours: FrameColours) -> [[Int]] {
        var drawing = bitmap(colours)
        frameColours.convert(&drawing)
        return (0..<colours.count).map { index in (0..<3).map { Int(drawing.pixels[index * 4 + $0]) } }
    }

    /// What the printer's model expects from device values, and what the design asks for.
    private func printed(_ rgb: [[Int]]) throws -> [[Double]] {
        let icc = try profile()
        let values = rgb.flatMap { $0.map { UInt16($0 * 257) } }
        var lab = [Double](repeating: 0, count: values.count)
        let status = icc.withUnsafeBytes {
            selphy_printer_predict_lab($0.bindMemory(to: UInt8.self).baseAddress, icc.count, SELPHY_INTENT_RELATIVE_COLORIMETRIC,
                                       values, &lab, rgb.count)
        }
        XCTAssertEqual(status, SELPHY_OK)
        return (0..<rgb.count).map { Array(lab[$0 * 3..<$0 * 3 + 3]) }
    }

    private func intended(_ colours: [UInt32]) -> [[Double]] {
        let values = colours.flatMap { [UInt16($0 >> 16 & 255) * 257, UInt16($0 >> 8 & 255) * 257, UInt16($0 & 255) * 257] }
        var lab = [Double](repeating: 0, count: values.count)
        _ = selphy_source_to_lab(nil, 0, values, &lab, colours.count)
        return (0..<colours.count).map { Array(lab[$0 * 3..<$0 * 3 + 3]) }
    }

    private func levels(_ colours: [UInt32]) -> [[Int]] { colours.map { [Int($0 >> 16 & 255), Int($0 >> 8 & 255), Int($0 & 255)] } }

    /// The white of the paper stays without ink, and the greys of texts and edges stay neutral
    /// and keep their order (no steps in the soft edges of the letters).
    func testWhiteStaysWhiteAndGreysStayNeutralAndInOrder() throws {
        let greys = (0...255).map { UInt32($0) * 0x010101 }
        for intent in [RenderingIntent.perceptual, .relativeColorimetric] {
            let device = converted(greys, try make(intent))
            XCTAssertEqual(device[255], [255, 255, 255], "\(intent)")
            let lab = try printed(device)
            for level in 1...255 { XCTAssertGreaterThanOrEqual(lab[level][0], lab[level - 1][0] - 0.3, "\(intent) \(level)") }
            for level in 32...255 {
                XCTAssertLessThan((lab[level][1] * lab[level][1] + lab[level][2] * lab[level][2]).squareRoot(), 4, "\(intent) \(level)")
            }
        }
    }

    /// The colours of the designs come closer to what was designed than plain sRGB numbers sent to
    /// the printer (by the profile's model).
    func testTheColoursOfTheFramesComeCloserToTheDesign() throws {
        let design: [UInt32] = [0xE7E2D6, 0x2C7A45, 0xB8902F, 0x9E1B25, 0xB3202A, 0x1D4D2F, 0xC9B27C, 0x333333, 0x8D1A22]
        let wanted = intended(design)
        func mean(_ lab: [[Double]]) -> Double {
            zip(lab, wanted).map { selphy_delta_e2000($0, $1) }.reduce(0, +) / Double(design.count)
        }
        let before = mean(try printed(levels(design)))
        for intent in [RenderingIntent.perceptual, .relativeColorimetric] {
            let after = mean(try printed(converted(design, try make(intent))))
            XCTAssertLessThan(after, before - 1, "\(intent): \(before) before, \(after) after")
        }
    }

    /// Runs of equal pixels are converted once: the result is the same as pixel by pixel, and the
    /// same as the conversion of the photos.
    func testRunsGiveTheSameAsSinglePixels() throws {
        let colours = try make(.perceptual)
        let mixed: [UInt32] = [0xE7E2D6, 0xE7E2D6, 0xE7E2D6, 0x2C7A45, 0xE7E2D6, 0xFFFFFF, 0xFFFFFF, 0x000000]
        let together = converted(mixed, colours)
        let transform = try ColorCorrectionService.ColorTransform(sourceICC: nil, printerICC: try profile(), intent: .perceptual,
                                                                  blackPointCompensation: true)
        for (index, colour) in mixed.enumerated() {
            XCTAssertEqual(together[index], converted([colour], colours)[0])
            XCTAssertEqual(together[index], transform.apply8(levels([colour])[0].map(UInt8.init)).map(Int.init))
        }
    }

    /// The preview shows the expected print of the converted colours: a frame's colour within the
    /// printer's reach looks as designed, not converted twice.
    func testThePreviewShowsTheExpectedPrint() throws {
        let design: [UInt32] = [0xE7E2D6, 0x2C7A45, 0xB8902F, 0xFFFFFF]
        let shown = converted(design, try make(.relativeColorimetric, .preview(paperWhite: false, monitorBlack: true)))
        XCTAssertEqual(shown[3], [255, 255, 255])
        for (index, colour) in shown.enumerated() {
            let packed = UInt32(colour[0] << 16 | colour[1] << 8 | colour[2])
            XCTAssertLessThan(selphy_delta_e2000(intended([packed])[0], intended([design[index]])[0]), 5, String(design[index], radix: 16))
        }
    }

    /// Rounded corners in a preview that simulates the paper: their tips have the colour of the border around the photo.
    func testRoundedCornersShowTheSimulatedPaper() throws {
        let photo = PrintRaster.Bitmap(width: 200, height: 300, pixels: [UInt8](repeating: 60, count: 200 * 300 * 4))
        let cell = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        for purpose in [FrameColours.Purpose.print, .preview(paperWhite: true, monitorBlack: false)] {
            let painter = SheetPainter(decoration: SheetDecoration(style: .rounded, colours: try make(.perceptual, purpose)), layout: .one)
            let framed = try painter.framedCell(photo: photo, cell: cell, texts: SheetTexts(), index: 0)
            let rect = painter.framedPhotoRect(photo: CGSize(width: 200, height: 300), cell: cell)
            func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(framed.pixels[((y * framed.width + x) * 4)..<((y * framed.width + x) * 4 + 3)]) }
            let border = pixel(2, 2)
            if purpose == .print { XCTAssertEqual(border, [255, 255, 255]) } else { XCTAssertNotEqual(border, [255, 255, 255], "the paper is simulated") }
            for (x, y) in [(rect.x, rect.y), (rect.x + rect.width - 1, rect.y), (rect.x + 3, rect.y + rect.height - 4), (rect.x + rect.width - 1, rect.y + rect.height - 1)] {
                XCTAssertEqual(pixel(x, y), border, "\(purpose)")
            }
        }
    }

    func testTheSameSettingsShareOneConversion() throws {
        let a = try make(.perceptual)
        XCTAssertTrue(a === (try make(.perceptual)))
        XCTAssertNotEqual(a, try make(.relativeColorimetric))
        XCTAssertNotEqual(a, try make(.perceptual, .preview(paperWhite: false, monitorBlack: false)))
        XCTAssertThrowsError(try FrameColours.make(printerICC: Data("not a profile".utf8), intent: .perceptual, blackPointCompensation: true,
                                                   purpose: .print))
    }

    /// A whole sheet: the backdrop is converted once, also under the frames' own drawings.
    func testTheBackdropOfASheetIsConvertedOnce() throws {
        let colours = try make(.perceptual)
        let stamp = converted([0xE7E2D6], colours)[0].map(UInt8.init)
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        let photo = PrintRaster.Bitmap(width: 60, height: 40, pixels: [UInt8](repeating: 128, count: 60 * 40 * 4))
        var decoration = SheetDecoration(style: .stamp, texts: [SheetTexts()], calendarYear: 2027, calendarMonth: 1, greetingYear: 2026)
        decoration.colours = colours
        let sheet = try PrintRaster.renderDecorated(places: [photo, nil], layout: .two, area: area, fit: .fit, decoration: decoration)
        // The corner of the empty place, and the corner of the framed one.
        for (x, y) in [(area.width - 5, area.height - 5), (45, 45)] {
            let i = (y * area.width + x) * 4
            XCTAssertEqual(Array(sheet.pixels[i..<i + 3]), stamp, "\(x), \(y)")
        }
    }
}
