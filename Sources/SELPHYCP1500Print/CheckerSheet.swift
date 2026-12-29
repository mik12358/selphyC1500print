import AppKit
import CoreText
import Foundation
import SELPHYColorCore

/// A ColorChecker printed by the app, to check the print by itself (owner's request, 2026-12-27): its
/// published colours, each as near as the SELPHY gets to it, in even patches that a scanner reads more
/// reliably than a photo. The scan is measured like that of any other checked print (ScanCheck).
///
/// The colours go through the printer's profile straight from their L*a*b* values, relative colorimetric
/// without black point compensation whatever is chosen for the photos: charts printed at any time are
/// then the same, and can be compared.
enum CheckerSheet {
    /// The editions offered: all the built-in ones but the 1976 original (owner, 2026-12-27).
    static let offered = ReferenceSet.builtIn.filter { $0.id != "classic-1976" }

    static func offered(id: String) -> ReferenceSet { offered.first { $0.id == id } ?? .default }

    static func edition(_ set: ReferenceSet) -> String {
        switch set.id {
        case "classic-before-2014", "sg-before-2014": tr("before November 2014")
        case "classic-after-2014", "sg-after-2014": tr("from November 2014")
        case "classic-2005": tr("2005 data")
        case "classic-babelcolor": tr("BabelColor average")
        default: set.edition
        }
    }

    static func title(_ set: ReferenceSet) -> String { "\(set.model.title), \(edition(set))" }

    // MARK: Layout

    /// The chart as it is looked at: the long side of the Postcard across.
    static let width = PrintRaster.postcardHeight, height = PrintRaster.postcardWidth

    /// The side of a patch, the white between two and the white above, in dots.
    static func measures(_ model: ColourTargetModel) -> (side: Int, gap: Int, top: Int) {
        model == .classic24 ? (225, 24, 75) : (90, 10, 66)
    }

    /// The patches in the order of the reference values, on the chart as it is looked at.
    static func patches(_ model: ColourTargetModel) -> [PrintRaster.PixelRect] {
        let (side, gap, top) = measures(model)
        let left = (width - model.columns * side - (model.columns - 1) * gap) / 2
        return (0..<model.patchCount).map { index in
            let place = model.place(of: index)
            return .init(x: left + place.column * (side + gap), y: top + place.row * (side + gap), width: side, height: side)
        }
    }

    /// Where a rectangle of the chart lies on the upright sheet (a quarter turn, as PrintRaster.turned).
    static func onSheet(_ rect: PrintRaster.PixelRect) -> PrintRaster.PixelRect {
        .init(x: rect.y, y: width - rect.x - rect.width, width: rect.height, height: rect.width)
    }

    // MARK: Making it

    /// The whole Postcard with the chart, and its patches as the areas to measure.
    static func make(_ reference: ReferenceSet, printerICC: Data, caption: String) throws -> (sheet: PrintRaster.Bitmap, check: ScanCheck) {
        let intended = reference.patches.map(\.lab)
        let dots = try device(intended, printerICC: printerICC)
        let expected = try predicted(dots, printerICC: printerICC)
        let rects = patches(reference.model)
        let (side, _, _) = measures(reference.model)

        let bottom = (rects.map { $0.y + $0.height }.max() ?? 0)
        var chart = try captioned(caption, in: CGRect(x: Double(rects[0].x), y: Double(bottom + 22), width: Double(width - 2 * rects[0].x), height: 40))
        for (rect, dot) in zip(rects, dots) {
            for y in rect.y..<rect.y + rect.height {
                for x in rect.x..<rect.x + rect.width {
                    let i = (y * width + x) * 4
                    chart.pixels[i] = dot[0]; chart.pixels[i + 1] = dot[1]; chart.pixels[i + 2] = dot[2]
                }
            }
        }

        // The middle of each patch, clear of its edges.
        let read = side * 4 / 5
        let areas = rects.indices.map { index in
            let place = onSheet(rects[index])
            return ScanCheck.Area(x: place.x + (side - read) / 2, y: place.y + (side - read) / 2, size: read,
                                  expected: expected[index].map(DeltaStats.round3), original: intended[index], name: reference.patches[index].name)
        }
        // Bare paper beside the patches, half way up.
        let white = onSheet(.init(x: rects[0].x / 2 - 24 + 12, y: height / 2 - 24, width: 48, height: 48))
        let check = ScanCheck(areas: areas, white: .init(x: white.x, y: white.y, size: 48, expected: [100, 0, 0]),
                              paperWhite: ScanCheckAnalysis.paperWhite(of: printerICC), chart: reference.id)
        return (PrintRaster.turned(chart), check)
    }

    /// The part of the Postcard to send for a target, and where it goes on the paper: the printer's own
    /// raster on the borderless Postcard, or what a Postcard with a border takes.
    static func raster(_ sheet: PrintRaster.Bitmap, withBorder: Bool) -> (raster: PrintRaster.Bitmap, area: PrintRaster.PixelRect) {
        guard withBorder else { return (BorderlessRaster.postcard.withBleed(sheet), BorderlessRaster.postcard.area) }
        let place = SheetPaper.withBorder.area
        var raster = PrintRaster.Bitmap(white: place.width, place.height)
        raster.paste(sheet, x: -place.x, y: -place.y)
        return (raster, SheetPaper.sentWithBorder)
    }

    private static func device(_ labs: [[Double]], printerICC: Data) throws -> [[UInt8]] {
        var input = labs.flatMap { $0 }
        var out = [UInt16](repeating: 0, count: input.count)
        let status = printerICC.withUnsafeBytes {
            selphy_printer_from_lab($0.bindMemory(to: UInt8.self).baseAddress, printerICC.count, &input, &out, labs.count)
        }
        if status != SELPHY_OK { throw ScanAnalysisError.core(status) }
        return labs.indices.map { index in (0..<3).map { UInt8((Int(out[index * 3 + $0]) * 255 + 32767) / 65535) } }
    }

    private static func predicted(_ dots: [[UInt8]], printerICC: Data) throws -> [[Double]] {
        var input = dots.flatMap { $0.map { UInt16($0) * 257 } }
        var out = [Double](repeating: 0, count: input.count)
        let status = printerICC.withUnsafeBytes {
            selphy_printer_predict_lab($0.bindMemory(to: UInt8.self).baseAddress, printerICC.count, SELPHY_INTENT_RELATIVE_COLORIMETRIC,
                                       &input, &out, dots.count)
        }
        if status != SELPHY_OK { throw ScanAnalysisError.core(status) }
        return dots.indices.map { [out[$0 * 3], out[$0 * 3 + 1], out[$0 * 3 + 2]] }
    }

    /// A white chart with one line of grey text in `box` (from the top), as large as it fits.
    private static func captioned(_ text: String, in box: CGRect) throws -> PrintRaster.Bitmap {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ColorCorrectionService.CorrectionError.bitmapContext
        }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)
        func line(_ size: CGFloat) -> CTLine {
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, size, nil),
                .init(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 0.3, green: 0.3, blue: 0.3, alpha: 1)]
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        }
        var size: CGFloat = 34
        while size > 10, CTLineGetTypographicBounds(line(size), nil, nil, nil) > box.width { size -= 1 }
        context.textPosition = CGPoint(x: box.minX, y: CGFloat(height) - box.maxY + 8)
        CTLineDraw(line(size), context)
        guard let image = context.makeImage() else { throw ColorCorrectionService.CorrectionError.bitmapContext }
        return try PrintRaster.bitmap(from: image)
    }
}
