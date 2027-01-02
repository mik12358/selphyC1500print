import CoreGraphics
import Foundation

/// How many of a photo's pixels fall on each inch of the sheet (1.3, owner's choice, 2026-12-13).
///
/// The SELPHY prints 300 dots per inch. A photo with fewer pixels than its place on the sheet is
/// enlarged (Lanczos, PrintRaster) and prints softer; the app shows its resolution on the sheet
/// and marks the photos below `lowPPI`. The place is the one the print makes: the layout, the
/// white border of several photos per sheet, *Fit* or *Fill*, the margin, and the photo's frame.
enum PrintResolution {
    /// Below this many pixels per inch a photo is marked (an enlargement of more than 1.5 times).
    static let lowPPI = 200.0

    /// The borderless Postcard, which the app proposes for the SELPHY.
    static let postcard = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)

    /// The photo's size on the sheet, in printer dots, along its own width (after the quarter
    /// turn the print may give it, it is the same side of the photo). `cell`: a place of its sheet, which depends on the
    /// other photos there (all its places have the same size); nil: as if it were the only photo.
    static func placedWidth(photo: CGSize, layout: SheetLayout, fit: PrintFit, style: SheetStyle,
                            spacing: PrintRaster.Spacing, area: PrintRaster.PixelRect = postcard, cell given: PrintRaster.PixelRect? = nil) -> Int {
        let w = max(1, Int(photo.width.rounded())), h = max(1, Int(photo.height.rounded()))
        let cell = layout == .one ? PrintRaster.PixelRect(x: 0, y: 0, width: area.width, height: area.height)
            : given ?? PrintRaster.cells(for: layout, photos: [CGSize(width: w, height: h)], width: area.width, height: area.height,
                                         decoration: SheetDecoration(style: style, spacing: spacing))[0]
        if style != .plain {
            let painter = SheetPainter(decoration: SheetDecoration(style: style, spacing: spacing), layout: layout)
            return painter.framedPhotoRect(photo: CGSize(width: w, height: h), cell: cell).width
        }
        // Without a frame: Fill applies to one photo per sheet only; several are always fitted.
        // The margin is measured from the edge of the paper, so on the area itself.
        let placed = layout == .one ? PrintRaster.placement(width: w, height: h, area: area, fit: fit, margin: spacing.margin)
            : PrintRaster.placement(width: w, height: h, area: cell, fit: .fit)
        return placed.turned ? placed.rect.height : placed.rect.width
    }

    /// The photo's pixels per inch on the sheet: 300 when it is printed dot for dot, more when it
    /// is reduced, fewer when it is enlarged.
    static func ppi(photo: CGSize, layout: SheetLayout, fit: PrintFit, style: SheetStyle,
                    spacing: PrintRaster.Spacing, area: PrintRaster.PixelRect = postcard, cell: PrintRaster.PixelRect? = nil) -> Double {
        let placed = placedWidth(photo: photo, layout: layout, fit: fit, style: style, spacing: spacing, area: area, cell: cell)
        return Double(PrintRaster.dpi) * Double(max(1, photo.width)) / Double(placed)
    }

    /// Whether the photo prints visibly softer than the printer can.
    static func isLow(_ ppi: Double) -> Bool { ppi < lowPPI }
}
