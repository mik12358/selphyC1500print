import CoreGraphics
import Foundation

/// How the SELPHY prints the borderless Postcard, and how a sheet is made so that it comes out as
/// laid out.
///
/// The app's raster of the borderless Postcard is the paper's: 1181 x 1748 dots, 100 x 148 mm. The
/// printer enlarges it past the paper on every side, and what falls outside the paper is lost: about
/// 3 mm of the raster at the left, 3.5 at the right, 4.5 at the top and 5.5 at the bottom.
///
/// The values are measured on paper: the sheet of `scripts/make-geometry-chart.py`, printed by the
/// owner on 2026-12-24 and scanned at 600 dpi (the paper comes out 100.0 x 148.1 mm). The raster
/// was enlarged by 6.9% across and 7.5% along, to 1263 x 1879 dots of the paper, give or take 2.
/// The patches of fine lines say the same without a ruler: the printer resampled the raster to
/// about 1264 dots across and 1873 along, so it probably enlarges by 1872 / 1748 (its own raster is
/// 1248 x 1872, in Gutenprint) both ways and drops what is too wide; the rest, along, is the feed
/// of the paper. The print is not in the middle of the paper: about 0.3 mm to the right, the same
/// on the owner's two prints, and 0.6 mm down, measured well on that one sheet only: correct `top`
/// first if other prints come out too high or too low.
///
/// So the sheet is laid out on the paper, as the preview shows it, then put where the printer's
/// enlargement brings it back to that place and size. The photos are still resampled once, straight
/// to their size in the raster. What lies outside the paper (the bleed) continues the edge of the
/// sheet, for the small shifts of the paper from print to print.
struct BorderlessEnlargement: Equatable, Sendable {
    /// The size the raster sent comes out at, in dots of the paper (300 to the inch).
    let canvasWidth = 1263, canvasHeight = 1879
    /// The raster the printer receives, the size of the paper.
    let width = PrintRaster.postcardWidth, height = PrintRaster.postcardHeight
    /// Where the paper lies on it.
    let left = 38, top = 59

    static let postcard = BorderlessEnlargement()

    /// The enlargement to make up for on this printer and paper; nil when there is none known.
    static func on(printer: String, paper: String, area: PrintRaster.PixelRect) -> BorderlessEnlargement? {
        guard PrinterSetup.isSELPHY(printer), PrinterSetup.canonicalPaper(paper) == PrinterSetup.borderlessPostcard,
              area == PrintRaster.PixelRect(x: 0, y: 0, width: postcard.width, height: postcard.height) else { return nil }
        return postcard
    }

    /// Where a rectangle of the paper goes in the raster sent, on whole dots.
    func sent(_ rect: PrintRaster.PixelRect) -> PrintRaster.PixelRect {
        func x(_ value: Int) -> Int { Int((Double((value + left) * width) / Double(canvasWidth)).rounded()) }
        func y(_ value: Int) -> Int { Int((Double((value + top) * height) / Double(canvasHeight)).rounded()) }
        let x0 = x(rect.x), y0 = y(rect.y)
        return PrintRaster.PixelRect(x: x0, y: y0, width: max(1, x(rect.x + rect.width) - x0), height: max(1, y(rect.y + rect.height) - y0))
    }

    /// A finished sheet of the paper's size as it must be sent: its edges continued over the bleed,
    /// then the whole brought to the size the printer receives.
    func sent(_ sheet: PrintRaster.Bitmap) throws -> PrintRaster.Bitmap {
        precondition(sheet.width == width && sheet.height == height)
        var canvas = PrintRaster.Bitmap(white: canvasWidth, canvasHeight)
        canvas.paste(sheet, x: left, y: top)
        canvas.continueEdges(of: PrintRaster.PixelRect(x: left, y: top, width: width, height: height),
                             left: true, right: true, top: true, bottom: true)
        return try PrintRaster.resampled(canvas, width: width, height: height)
    }
}

extension PrintRaster.Bitmap {
    /// Repeats the outermost dots of `rect` out to the edges of the bitmap, on the sides asked for.
    mutating func continueEdges(of rect: PrintRaster.PixelRect, left: Bool, right: Bool, top: Bool, bottom: Bool) {
        let x0 = max(0, rect.x), x1 = min(width, rect.x + rect.width)
        let y0 = max(0, rect.y), y1 = min(height, rect.y + rect.height)
        guard x0 < x1, y0 < y1 else { return }
        let width = self.width, height = self.height
        pixels.withUnsafeMutableBufferPointer { dots in
            func copy(_ from: Int, _ to: Int) { for channel in 0..<4 { dots[to + channel] = dots[from + channel] } }
            for y in y0..<y1 {
                let row = y * width
                if left { for x in 0..<x0 { copy((row + x0) * 4, (row + x) * 4) } }
                if right { for x in x1..<width { copy((row + x1 - 1) * 4, (row + x) * 4) } }
            }
            // The rows after the sides, so that the corners are continued too.
            if top { for y in 0..<y0 { for x in 0..<width { copy((y0 * width + x) * 4, (y * width + x) * 4) } } }
            if bottom { for y in y1..<height { for x in 0..<width { copy(((y1 - 1) * width + x) * 4, (y * width + x) * 4) } } }
        }
    }
}
