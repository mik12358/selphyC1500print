import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One sheet with two versions of the same photograph, the original and the corrected copy,
/// judged side by side: both come out of the same ribbon panel, head pass and paper, so the only
/// difference between them is the correction. Which half holds which version is drawn at random
/// with the plan and kept in the key.
///
/// The sheet is the borderless Postcard in printer dots (1181 x 1748 at 300 dpi, PrintRaster), so
/// it is printed dot for dot: a landscape-oriented photograph goes twice on a portrait sheet (top
/// and bottom halves), a portrait-oriented one twice on a landscape sheet (left and right). The
/// sheet is tagged sRGB like every corrected copy, so the printing path sends its values unchanged:
/// - the corrected half is the corrected copy, drawn without any colour conversion;
/// - the original half is the original converted to sRGB by ColorSync (relative colorimetric for
///   matrix profiles), which is what printing the original file does on this route.
enum PairSheet {
    static let longSide = PrintRaster.postcardHeight
    static let shortSide = PrintRaster.postcardWidth
    /// White border and gap between the halves (4 mm), so a borderless print crops nothing.
    static let margin = 48

    struct Layout: Equatable {
        var width: Int, height: Int
        /// The two image rectangles in pixel coordinates from the top-left corner: first is top or left.
        var first: CGRect, second: CGRect
        var sideBySide: Bool { width > height }
    }

    /// Where the two copies of a `width` x `height` picture go on the sheet.
    static func layout(width: Int, height: Int) -> Layout {
        let portraitPicture = height > width
        let (sheetWidth, sheetHeight) = portraitPicture ? (longSide, shortSide) : (shortSide, longSide)
        let slotWidth = portraitPicture ? Double(sheetWidth - 3 * margin) / 2 : Double(sheetWidth - 2 * margin)
        let slotHeight = portraitPicture ? Double(sheetHeight - 2 * margin) : Double(sheetHeight - 3 * margin) / 2
        let scale = min(slotWidth / Double(width), slotHeight / Double(height))
        let w = (Double(width) * scale).rounded(), h = (Double(height) * scale).rounded()
        func slot(_ index: Int) -> CGRect {
            let x = portraitPicture ? Double(margin) + Double(index) * (slotWidth + Double(margin)) : Double(margin)
            let y = portraitPicture ? Double(margin) : Double(margin) + Double(index) * (slotHeight + Double(margin))
            return CGRect(x: (x + (slotWidth - w) / 2).rounded(), y: (y + (slotHeight - h) / 2).rounded(), width: w, height: h)
        }
        return Layout(width: sheetWidth, height: sheetHeight, first: slot(0), second: slot(1))
    }

    /// The original as it is sent to the printer when printed as it is: converted to sRGB by
    /// ColorSync at 16 bits, EXIF orientation applied.
    static func originalAsSRGB(_ url: URL) throws -> CGImage {
        let loaded = try ColorCorrectionService.loadSource(from: url, forceSRGB: true)
        let (width, height) = ColorCorrectionService.orientedSize(width: loaded.width, height: loaded.height, orientation: loaded.orientation)
        let pixels = try ColorCorrectionService.convertRGBX16Pixels(
            loaded.pixels, width: loaded.width, height: loaded.height, transform: nil, orientation: loaded.orientation)
        return try ColorCorrectionService.makeImage(rgbx: pixels, width: width, height: height, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    static func image(at url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, PhotoFiles.primaryIndex(source), nil) else {
            throw ColorCorrectionService.CorrectionError.unreadableImage(url)
        }
        return image
    }

    /// Makes the sheet and writes it as an sRGB PNG at 300 ppi. Both halves already hold sRGB
    /// values: they are read without any colour conversion and only scaled (Lanczos in linear
    /// light, PrintRaster).
    static func write(original: CGImage, corrected: CGImage, correctedFirst: Bool, to url: URL) throws {
        let layout = layout(width: original.width, height: original.height)
        var sheet = PrintRaster.Bitmap(white: layout.width, layout.height)
        let halves = correctedFirst ? [corrected, original] : [original, corrected]
        for (image, rect) in zip(halves, [layout.first, layout.second]) {
            let half = try PrintRaster.resampled(try PrintRaster.bitmap(from: image), width: Int(rect.width), height: Int(rect.height))
            sheet.paste(half, x: Int(rect.minX), y: Int(rect.minY))
        }
        let image = try PrintRaster.image(from: sheet, space: CGColorSpace(name: CGColorSpace.sRGB)!)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ColorCorrectionService.CorrectionError.imageEncoding(url)
        }
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ColorCorrectionService.CorrectionError.imageEncoding(url)
        }
    }
}
