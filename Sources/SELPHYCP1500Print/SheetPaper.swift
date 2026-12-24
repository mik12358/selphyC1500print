import CoreGraphics

/// The paper a sheet of photos is made for on the SELPHY: the Postcard, borderless or with a border.
///
/// With a border the printer does not resample: a dot sent is a dot printed. Measured on the sheet of
/// `scripts/make-geometry-chart.py --border`, printed by the owner and scanned at 1200 dpi
/// (2026-12-24): enlarged by -0.15% across and 0.2% along, no bands in the fine lines (the
/// borderless Postcard: 6.9% and 7.5%, with bands). But the page comes out moved on the paper, by 34
/// dots to the right and 51 down (2.9 and 4.3 mm; about as on the owner's prints of 2026-12-13 and
/// 2026-12-20). Of the 1121 x 1660 dots macOS lets the app print on, 5.4 mm stay white at the left
/// and 7.9 at the top, and the last ones at the right and at the bottom fall off the paper. What is
/// left white there cannot be printed on, so the sheet keeps as much white on the other two sides.
enum SheetPaper: Equatable, Sendable {
    case borderless, withBorder

    /// Where the sheet lies on the paper, in printer dots of the 1181 x 1748 of the whole Postcard:
    /// what the previews show.
    var area: PrintRaster.PixelRect {
        switch self {
        case .borderless: PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        case .withBorder: PrintRaster.PixelRect(x: 64, y: 95, width: Self.sentWithBorder.width, height: Self.sentWithBorder.height)
        }
    }

    /// What macOS declares printable on the Postcard with a border.
    static let printableWithBorder = PrintRaster.PixelRect(x: 30, y: 44, width: 1121, height: 1660)
    /// Where the sheet goes in the page sent, for the printer to put it in the middle of the paper:
    /// from the first dot that can be printed on.
    static let sentWithBorder = PrintRaster.PixelRect(x: 30, y: 44, width: 1054, height: 1558)

    /// The place of a sheet asked for with a border in the page sent; any other paper or printer
    /// keeps its whole printable `area`.
    static func sentArea(printer: String, paper: String, printable area: PrintRaster.PixelRect) -> PrintRaster.PixelRect {
        PrinterSetup.isSELPHY(printer) && PrinterSetup.isBorderedPostcard(PrinterSetup.canonicalPaper(paper)) && area == printableWithBorder
            ? sentWithBorder : area
    }
}
