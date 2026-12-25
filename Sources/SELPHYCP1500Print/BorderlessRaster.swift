import AppKit
import ImageIO
import UniformTypeIdentifiers

/// The borderless Postcard as the SELPHY itself prints it: 1248 x 1872 dots, 105.7 x 158.5 mm, a
/// little past the 100 x 148 mm of the paper on every side.
///
/// A page of the paper's size (1181 x 1748 dots), which is what macOS makes, is enlarged by the
/// printer to that raster, and so resampled. A JPEG that already has its size is not: a dot sent is a
/// dot printed. Measured on the owner's print of 2026-12-25 (the sheet of
/// `scripts/make-geometry-chart.py` at this size, sent as a JPEG, scanned at 600 dpi): 79.9 x 120.5 mm
/// for 80 x 120, and lines one dot wide with even contrast all over, with none of the bands that any
/// resampling leaves. So a borderless sheet is made here at this size and sent as it is
/// (`BorderlessJob`); the print system and the printer have nothing left to scale.
///
/// The sheet is laid out on the paper, as the preview shows it, and put where the paper passes under
/// the raster. What lies outside the paper (the bleed) continues the edge of the sheet: that is
/// what is lost, and what shows when the paper lies a little to one side.
struct BorderlessRaster: Equatable, Sendable {
    /// The printer's own raster.
    let width = 1248, height = 1872
    /// Where the paper lies on it. In the middle it would be at 33.5 and 62; the prints come out about
    /// 0.4 mm to the right and 0.6 mm down (three of the owner's prints across: 0.3, 0.3 and 0.5 mm;
    /// two along: 0.55 and 0.75 mm).
    let left = 29, top = 54

    static let postcard = BorderlessRaster()

    /// The raster to make for this printer and paper; nil for any other than the SELPHY's borderless
    /// Postcard: the sheet then has the size of the printable area.
    static func on(printer: String, paper: String, area: PrintRaster.PixelRect) -> BorderlessRaster? {
        guard PrinterSetup.isSELPHY(printer), PrinterSetup.canonicalPaper(paper) == PrinterSetup.borderlessPostcard,
              area == PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight) else { return nil }
        return postcard
    }

    /// Where the raster lies on the paper: its corner is outside it.
    var area: PrintRaster.PixelRect { PrintRaster.PixelRect(x: -left, y: -top, width: width, height: height) }

    /// Where a rectangle of the paper goes in the raster.
    func placed(_ rect: PrintRaster.PixelRect) -> PrintRaster.PixelRect {
        PrintRaster.PixelRect(x: rect.x + left, y: rect.y + top, width: rect.width, height: rect.height)
    }

    /// A finished sheet of the paper's size with its edges continued over the bleed, dot for dot.
    func withBleed(_ sheet: PrintRaster.Bitmap) -> PrintRaster.Bitmap {
        var raster = PrintRaster.Bitmap(white: width, height)
        raster.paste(sheet, x: left, y: top)
        raster.continueEdges(of: PrintRaster.PixelRect(x: left, y: top, width: sheet.width, height: sheet.height),
                             left: true, right: true, top: true, bottom: true)
        return raster
    }

    /// The part of a raster that stays on the paper, dot for dot.
    func onPaper(_ raster: PrintRaster.Bitmap) -> PrintRaster.Bitmap {
        var paper = PrintRaster.Bitmap(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight)
        paper.paste(raster, x: -left, y: -top)
        return paper
    }

    func isRaster(_ bitmap: PrintRaster.Bitmap) -> Bool { bitmap.width == width && bitmap.height == height }

    /// A sheet kept in the queue or the history by a version up to 2.0.1, which sent the paper's size
    /// for the printer to enlarge (to 1263 x 1879 dots of the paper, with the paper at 38, 59: measured
    /// on the print of 2026-12-24). The app enlarges it now, once, to the same place and size.
    func enlarged(_ sheet: PrintRaster.Bitmap) throws -> PrintRaster.Bitmap {
        let printed = try PrintRaster.resampled(sheet, width: 1263, height: 1879)
        var raster = PrintRaster.Bitmap(white: width, height)
        raster.paste(printed, x: left - 38, y: top - 59)
        return raster
    }
}

/// Sends a borderless sheet to the SELPHY.
///
/// The printer enlarges a page of the print system, and takes a JPEG of its own raster's size as it is
/// (BorderlessRaster). The JPEG goes through the printer's queue, which hands it to an AirPrint printer
/// byte for byte (its PPD has a pass-through for JPEG) with the paper, no margins and the copies: the
/// request the owner tried on paper on 2026-12-25, but for print-scaling: that one asked for "fill", which
/// macOS does not pass on, and the printer's own choice should be the same without margins. The queue waits for the printer, reports its
/// problems and can be paused, as for any other job.
@MainActor
enum BorderlessJob {
    /// Returns the id of the job. Of what was chosen in the print dialog it takes the printer, the copies and black and white.
    static func send(_ raster: PrintRaster.Bitmap, title: String, info: NSPrintInfo) async throws -> Int {
        let printer = info.printer.name, copies = PrintService.copies(in: info), grayscale = PrintService.isGrayscale(info)
        return try await Task.detached(priority: .userInitiated) {
            try PrintQueue.send(jpeg: try PrintRaster.jpeg(from: raster), title: title, to: printer,
                                paper: PrinterSetup.borderlessPostcard, copies: copies, grayscale: grayscale)
        }.value
    }
}

extension PrintRaster {
    /// A raster as the JPEG sent to the printer, of the same kind as the one tried on paper: baseline,
    /// best quality, every dot with its own colour (4:4:4), 300 dpi, no profile (the printer takes sRGB).
    static func jpeg(from bitmap: Bitmap) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ColorCorrectionService.CorrectionError.bitmapContext
        }
        CGImageDestinationAddImage(destination, try image(from: bitmap), [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let plain = plainJPEG(data as Data) else {
            throw ColorCorrectionService.CorrectionError.bitmapContext
        }
        return plain
    }

    /// The same JPEG with a JFIF header at 300 dpi in place of its headers and metadata; the picture is
    /// not touched. nil: not a JPEG.
    static func plainJPEG(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        var plain: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0, 16, 0x4A, 0x46, 0x49, 0x46, 0, 1, 1, 1, 0x01, 0x2C, 0x01, 0x2C, 0, 0]
        var index = 2
        while index + 4 <= bytes.count, bytes[index] == 0xFF {
            let marker = bytes[index + 1]
            let end = index + 2 + Int(bytes[index + 2]) << 8 + Int(bytes[index + 3])
            guard end <= bytes.count else { return nil }
            // The scan: from here on it is the picture.
            if marker == 0xDA { return Data(plain + bytes[index...]) }
            let isMetadata = (0xE0...0xEF).contains(marker) || marker == 0xFE
            if !isMetadata { plain += bytes[index..<end] }
            index = end
        }
        return nil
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
