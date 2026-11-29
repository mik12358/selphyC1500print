import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One sheet with two versions of the same photograph, the original and the corrected copy,
/// judged side by side: both come out of the same ribbon panel, head pass and paper, so the only
/// difference between them is the correction. Which half holds which version is drawn at random
/// with the plan and kept in the key.
///
/// The sheet is 6 x 4 in at 300 ppi: a landscape-oriented photograph goes twice on a portrait
/// sheet (top and bottom halves), a portrait-oriented one twice on a landscape sheet (left and
/// right). The sheet is tagged sRGB like every corrected copy, so the printing path sends its
/// values unchanged:
/// - the corrected half is the corrected copy, drawn without any colour conversion;
/// - the original half is the original converted to sRGB by ColorSync (relative colorimetric for
///   matrix profiles), which is what printing the original file from Preview does on this route.
enum PairSheet {
    static let longSide = 1800
    static let shortSide = 1200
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
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ColorCorrectionService.CorrectionError.unreadableImage(url)
        }
        return image
    }

    /// Draws the sheet and writes it as an sRGB PNG at 300 ppi.
    static func write(original: CGImage, corrected: CGImage, correctedFirst: Bool, to url: URL) throws {
        let layout = layout(width: original.width, height: original.height)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: layout.width, height: layout.height, bitsPerComponent: 8, bytesPerRow: layout.width * 4,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
            throw ColorCorrectionService.CorrectionError.bitmapContext
        }
        context.setFillColor(CGColor(colorSpace: sRGB, components: [1, 1, 1, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: layout.width, height: layout.height))
        context.interpolationQuality = .high
        // Core Graphics counts y from the bottom.
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: CGFloat(layout.height) - rect.maxY, width: rect.width, height: rect.height)
        }
        // Both halves already hold sRGB values: tagged with the context's own colour space, they
        // are drawn without any colour conversion (only scaled).
        let originalHalf = original.copy(colorSpace: sRGB) ?? original
        let correctedHalf = corrected.copy(colorSpace: sRGB) ?? corrected
        context.draw(correctedFirst ? correctedHalf : originalHalf, in: flipped(layout.first))
        context.draw(correctedFirst ? originalHalf : correctedHalf, in: flipped(layout.second))
        guard let sheet = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ColorCorrectionService.CorrectionError.imageEncoding(url)
        }
        CGImageDestinationAddImage(destination, sheet, [kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ColorCorrectionService.CorrectionError.imageEncoding(url)
        }
    }
}
