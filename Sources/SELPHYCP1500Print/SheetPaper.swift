import CoreGraphics

/// The paper a sheet of photos is made for on the SELPHY: the Postcard, borderless or with a border.
///
/// With a border the printer does not resample: a dot sent is a dot printed. Measured on the sheet of
/// `scripts/make-geometry-chart.py --border`, printed by the owner and scanned at 1200 dpi
/// (2026-12-24): enlarged by -0.15% across and 0.2% along, no bands in the fine lines (the
/// borderless Postcard: 6.9% and 7.5%, with bands). That sheet came out 34 dots to the right and 51
/// down; 29.5 and 43.7 of them were the unprintable border added twice in the print job, made right
/// since (`PrintImageView.locationOfPrintRect`). What is left, 4 and 7 dots, is the printer's: the
/// sheet leaves out the last dots at the right and at the bottom, to be in the middle of the paper.
enum SheetPaper: Equatable, Sendable {
    case borderless, withBorder

    /// Where the sheet lies on the paper, in printer dots of the 1181 x 1748 of the whole Postcard:
    /// what the previews show.
    var area: PrintRaster.PixelRect {
        switch self {
        case .borderless: PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        case .withBorder: PrintRaster.PixelRect(x: 34, y: 51, width: Self.sentWithBorder.width, height: Self.sentWithBorder.height)
        }
    }

    /// The white the printer leaves at the sides (x) and above and below (y) of a printable area, in
    /// dots: as measured for the sheet sent to the Postcard with a border, else what the paper declares.
    static func border(around area: PrintRaster.PixelRect) -> (x: Int, y: Int) {
        let sent = area.width == sentWithBorder.width && area.height == sentWithBorder.height
        let place = sent ? withBorder.area : area
        return (max(0, place.x), max(0, place.y))
    }

    /// What macOS declares printable on the Postcard with a border.
    static let printableWithBorder = PrintRaster.PixelRect(x: 30, y: 44, width: 1121, height: 1660)
    /// Where the sheet goes in the page sent, for the printer to put it in the middle of the paper:
    /// from the first dot that can be printed on.
    static let sentWithBorder = PrintRaster.PixelRect(x: 30, y: 44, width: 1112, height: 1646)

    /// The place of a sheet asked for with a border in the page sent; any other paper or printer
    /// keeps its whole printable `area`.
    static func sentArea(printer: String, paper: String, printable area: PrintRaster.PixelRect) -> PrintRaster.PixelRect {
        PrinterSetup.isSELPHY(printer) && PrinterSetup.isBorderedPostcard(PrinterSetup.canonicalPaper(paper)) && area == printableWithBorder
            ? sentWithBorder : area
    }
}
