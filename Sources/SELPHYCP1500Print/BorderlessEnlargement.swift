import CoreGraphics
import Foundation

/// How the SELPHY prints the borderless Postcard, and how a sheet is made so that it comes out as
/// laid out.
///
/// The app's raster of the borderless Postcard is the paper's: 1181 x 1748 dots, 100 x 148 mm. The
/// printer's own is larger, 1248 x 1872 dots (105.7 x 158.5 mm: the size Gutenprint gives for it),
/// so that the ink runs past the paper on every side. The printer enlarges what it receives to that
/// size, by 5.7% across and 7.1% along, and what falls outside the paper is lost: about 2.7 mm of
/// the raster at each side, 4.9 mm at the top and at the bottom. Measured on the owner's print of
/// 2026-12-24, matched with the raster sent: 5.9% and 7.4%, 2.5 to 3 mm and 4 to 6 mm; the white
/// border of 2 mm at the sides was gone.
///
/// So the sheet is laid out on the paper, as the preview shows it, then put where the printer's
/// enlargement brings it back to that place and size. The photos are still resampled once, straight
/// to their size in the raster. What lies outside the paper (the bleed) continues the edge of the
/// sheet, for the small shifts of the paper from print to print.
struct BorderlessEnlargement: Equatable, Sendable {
    /// The printer's own raster.
    let canvasWidth = 1248, canvasHeight = 1872
    /// The raster the printer receives, the size of the paper.
    let width = PrintRaster.postcardWidth, height = PrintRaster.postcardHeight
    /// Where the paper lies on the printer's raster: in its middle (on whole dots).
    let left = 33, top = 62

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
