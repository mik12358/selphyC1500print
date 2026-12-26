import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns a photo into the sheet the printer takes: 1248 x 1872 dots, JPEG, sRGB.
enum TestPicture {
    static func jpeg(from url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let width = CPNPSession.Sheet.width, height = CPNPSession.Sheet.height
        let data = try Data(contentsOf: url)
        func unreadable() -> CPNPSession.Problem { CPNPSession.Problem(errorDescription: "non riesco a leggere questa immagine") }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4000,
              ] as CFDictionary) else { throw unreadable() }
        // A sheet made for the printer goes as it is.
        if CGImageSourceGetType(source) as String? == UTType.jpeg.identifier, image.width == width, image.height == height { return data }

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw unreadable() }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        var size = CGSize(width: image.width, height: image.height)
        let isWide = image.width > image.height
        if isWide { context.rotate(by: .pi / 2) }
        let sheet = isWide ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let scale = max(sheet.width / size.width, sheet.height / size.height)
        size = CGSize(width: size.width * scale, height: size.height * scale)
        context.draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))

        let output = NSMutableData()
        guard let result = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { throw unreadable() }
        CGImageDestinationAddImage(destination, result, [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw unreadable() }
        return output as Data
    }
}
