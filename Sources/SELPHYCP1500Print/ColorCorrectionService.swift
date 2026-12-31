import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import SELPHYColorCore

/// Pre-correction for the SELPHY's fixed internal color pipeline.
///
/// The Farbenwerk profile describes the complete printer response. We convert
/// source-image RGB through PCS into the profile's RGB input values, then tag
/// those numeric values as sRGB for the SELPHY's normal fixed processing path.
/// The conversion itself runs in the portable LittleCMS-based colour core
/// (`SELPHYColorCore`). The workflow was checked on physical prints measured
/// with a scanner (track P in Documentation/ROADMAP.md).
enum ColorCorrectionService {
    struct Result {
        let files: [URL]
        let folder: URL
        /// RGB sources without an embedded profile: interpreted as sRGB.
        var assumedSRGBSources: [URL] = []
        /// Grayscale, CMYK, Lab or indexed sources: converted to sRGB by Core Graphics first.
        var convertedSources: [URL] = []
        /// Whether black point compensation was really applied (forced for v4 perceptual/saturation).
        var effectiveBlackPointCompensation = false
    }

    /// How the colour of a source was interpreted.
    enum SourceInterpretation {
        case embeddedProfile
        case assumedSRGB
        case convertedToSRGB
    }

    /// Upper bound on decoded pixels (the 16-bit working buffer needs 8 bytes/pixel).
    static let maximumPixelCount = 100_000_000

    enum CorrectionError: LocalizedError {
        case unreadableImage(URL)
        case unsupportedColorSpace(URL)
        case highDynamicRange(URL)
        case tooManyPixels(URL)
        case profileLoad(String)
        case transformCreation(String)
        case bitmapContext
        case imageEncoding(URL)
        case cancelled

        var errorDescription: String? {
            switch self {
            case .unreadableImage(let url):
                return trf("Unable to read the image: %@", url.lastPathComponent)
            case .unsupportedColorSpace(let url):
                return trf("Unsupported colour space (RGB, greyscale, CMYK, Lab are accepted): %@", url.lastPathComponent)
            case .highDynamicRange(let url):
                return trf("%@ is an HDR image (PQ or HLG): it cannot be printed as it is. Export it as a standard (SDR) image first.", url.lastPathComponent)
            case .tooManyPixels(let url):
                return trf("%@ is too large: the app reads photos of up to %d megapixels. Export it smaller first.", url.lastPathComponent,
                           ColorCorrectionService.maximumPixelCount / 1_000_000)
            case .profileLoad(let detail):
                return trf("Unable to load the ICC profile: %@", detail)
            case .transformCreation(let detail):
                return trf("Unable to create the colour transform: %@", detail)
            case .bitmapContext:
                return tr("Unable to create the RGB bitmap buffer.")
            case .imageEncoding(let url):
                return trf("Unable to generate the temporary image: %@", url.lastPathComponent)
            case .cancelled:
                return tr("Conversion cancelled.")
            }
        }
    }

    /// Owns a `selphy_transform`. Immutable after creation, so it can be shared across
    /// the images of one batch that use the same source profile, and across threads: LittleCMS
    /// (built with HasTHREADS) keeps no per-call state in a transform, which is why `@unchecked`.
    final class ColorTransform: @unchecked Sendable {
        private let handle: OpaquePointer
        let effectiveBlackPointCompensation: Bool

        /// Source to the working space of the photo adjustments.
        init(toWorkingSpaceFrom sourceICC: Data?) throws {
            var created: OpaquePointer?
            let status: selphy_status = (sourceICC ?? Data()).withUnsafeBytes { bytes in
                selphy_working_transform_create(bytes.isEmpty ? nil : bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &created)
            }
            guard status == SELPHY_OK, let created else {
                throw CorrectionError.transformCreation(String(cString: selphy_status_message(status)))
            }
            handle = created
            effectiveBlackPointCompensation = false
        }

        init(
            sourceICC: Data?,
            printerICC: Data,
            intent: RenderingIntent,
            blackPointCompensation: Bool,
            exact: Bool = false
        ) throws {
            var options = selphy_options(
                intent: intent.coreValue,
                black_point_compensation: blackPointCompensation ? 1 : 0,
                exact: exact ? 1 : 0
            )
            var created: OpaquePointer?
            let status: selphy_status = printerICC.withUnsafeBytes { printerBytes in
                let printerBase = printerBytes.bindMemory(to: UInt8.self).baseAddress
                // An empty Data still yields a non-nil pointer in Swift; the core expects
                // NULL (with size 0) for "no embedded profile, assume sRGB".
                if let sourceICC, !sourceICC.isEmpty {
                    return sourceICC.withUnsafeBytes { sourceBytes in
                        selphy_transform_create(
                            sourceBytes.bindMemory(to: UInt8.self).baseAddress, sourceBytes.count,
                            printerBase, printerBytes.count,
                            &options, &created
                        )
                    }
                }
                return selphy_transform_create(nil, 0, printerBase, printerBytes.count, &options, &created)
            }
            guard status == SELPHY_OK, let created else {
                let message = String(cString: selphy_status_message(status))
                if status == SELPHY_ERR_PRINTER_PROFILE || status == SELPHY_ERR_PRINTER_UNSUPPORTED {
                    throw CorrectionError.profileLoad(message)
                }
                throw CorrectionError.transformCreation(message)
            }
            handle = created
            effectiveBlackPointCompensation = selphy_transform_effective_bpc(created) != 0
        }

        deinit { selphy_transform_free(handle) }

        func apply16(_ input: UnsafePointer<UInt16>, to output: UnsafeMutablePointer<UInt16>, pixelCount: Int) {
            selphy_transform_apply_rgb16(handle, input, output, pixelCount)
        }

        /// Packed 8-bit R, G, B values (converted in 16 bits, rounded once).
        func apply8(_ packedRGB: [UInt8]) -> [UInt8] {
            var output = [UInt8](repeating: 0, count: packedRGB.count)
            selphy_transform_apply_rgb8(handle, packedRGB, &output, packedRGB.count / 3)
            return output
        }
    }

    /// `adjustments`: those of the photos that have some. `ready`: the copies already made that are still good, by their
    /// photo; they are taken over into the new folder instead of being converted again.
    static func prepareCopies(
        from sourceURLs: [URL],
        printerProfileURL: URL,
        intent: RenderingIntent,
        blackPointCompensation: Bool,
        adjustments: [URL: PhotoAdjustments] = [:],
        reusing ready: [URL: URL] = [:],
        temporaryParent: URL? = nil,
        progress: ((_ completed: Int, _ total: Int) -> Void)? = nil,
        shouldCancel: (() -> Bool)? = nil
    ) throws -> Result {
        let printerICC: Data
        do {
            // The profile comes from a security-scoped bookmark: in the sandbox it can be read
            // only with access open.
            printerICC = try printerProfileURL.withSecurityScope { try Data(contentsOf: $0) }
        } catch {
            throw CorrectionError.profileLoad(error.localizedDescription)
        }
        // Fail before touching any source if the printer profile is unusable.
        let validation = try ColorTransform(
            sourceICC: nil,
            printerICC: printerICC,
            intent: intent,
            blackPointCompensation: blackPointCompensation
        )

        let sessionFolder = try makeSessionFolder(in: temporaryParent)
        // The same transform serves the photos without a profile of their own.
        var transformCache: [Data: ColorTransform] = [Data(): validation]
        var outputs: [URL] = []
        var assumedSRGB: [URL] = []
        var converted: [URL] = []

        // A one-photo pipeline: while a corrected photo is written (PNG encoding uses one
        // core), the next one is decoded and converted (on every core). At most one photo waits to
        // be written; the files are the same as writing each one before converting the next.
        let writer = DispatchQueue(label: "SELPHY copy writer", qos: .userInitiated)
        let writing = DispatchGroup()
        let writeFailure = WriteFailure()
        func waitForWriter() throws {
            writing.wait()
            if let error = writeFailure.error { throw error }
        }

        do {
            progress?(0, sourceURLs.count)
            for sourceURL in sourceURLs {
                // Cancellation is checked between photos and at the end; a photo being converted is finished.
                if shouldCancel?() == true { throw CorrectionError.cancelled }
                let hasAccess = sourceURL.startAccessingSecurityScopedResource()
                defer {
                    if hasAccess {
                        sourceURL.stopAccessingSecurityScopedResource()
                    }
                }

                // "<name>_SELPHY.png", numbered if two sources share a name.
                let outputURL = ExportService.uniqueURL(
                    in: sessionFolder,
                    baseName: ExportService.baseName(forCopyOf: sourceURL),
                    pathExtension: OutputFormat.png.fileExtension
                )

                // A copy removed meanwhile (after 24 hours) is simply made again.
                if let copy = ready[sourceURL], (try? FileManager.default.copyItem(at: copy, to: outputURL)) != nil {
                    outputs.append(outputURL)
                    progress?(outputs.count, sourceURLs.count)
                    continue
                }

                let corrected = try correct(
                    sourceURL: sourceURL,
                    outputURL: outputURL,
                    printerICC: printerICC,
                    intent: intent,
                    blackPointCompensation: blackPointCompensation,
                    adjustments: adjustments[sourceURL] ?? PhotoAdjustments.none,
                    transformCache: &transformCache
                )
                // The previous photo is written by now (one waiting at most).
                try waitForWriter()
                if !outputs.isEmpty { progress?(outputs.count, sourceURLs.count) }
                // Reserved now, so that the next photo of the same name gets another one.
                FileManager.default.createFile(atPath: outputURL.path, contents: nil)
                outputs.append(outputURL)
                writer.async(group: writing) {
                    do {
                        try corrected.write()
                    } catch {
                        writeFailure.error = error
                    }
                }
                switch corrected.interpretation {
                case .embeddedProfile: break
                case .assumedSRGB: assumedSRGB.append(sourceURL)
                case .convertedToSRGB: converted.append(sourceURL)
                }
            }
            try waitForWriter()
            // Cancelled during the last photo, or the only one: a print waiting for these copies must not go on.
            if shouldCancel?() == true { throw CorrectionError.cancelled }
            if !outputs.isEmpty { progress?(outputs.count, sourceURLs.count) }
        } catch {
            // A photo still being written is finished before the folder goes.
            writing.wait()
            try? FileManager.default.removeItem(at: sessionFolder)
            throw error
        }

        return Result(
            files: outputs, folder: sessionFolder,
            assumedSRGBSources: assumedSRGB, convertedSources: converted,
            effectiveBlackPointCompensation: validation.effectiveBlackPointCompensation
        )
    }

    /// A decoded source: 16-bit big-endian RGBX pixels (not yet oriented) plus how its colour
    /// was interpreted.
    struct LoadedSource {
        fileprivate(set) var pixels: Data
        let width: Int
        let height: Int
        let orientation: Int
        /// ICC data of the pixels' colour space (once adjusted: the working space); nil means they are sRGB.
        fileprivate(set) var embeddedICC: Data?
        let interpretation: SourceInterpretation
        let dpi: (width: Double, height: Double)?
        /// Profile description reported by ImageIO (e.g. "sRGB IEC61966-2.1"), if any.
        let profileName: String?
        /// Colour model of the file as decoded by ImageIO (RGB, Gray, CMYK...).
        let colorModel: String?
    }

    /// Decodes the first image of a file to 16-bit RGBX.
    /// - Parameters:
    ///   - maxDimension: if the longest side is larger, the image is scaled down while decoding
    ///     (used by the preview; the export always decodes at full size).
    ///   - forceSRGB: decode into sRGB even when the file has its own profile.
    static func loadSource(from sourceURL: URL, maxDimension: Int? = nil, forceSRGB: Bool = false) throws -> LoadedSource {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, PhotoFiles.primaryIndex(source), nil) else {
            throw CorrectionError.unreadableImage(sourceURL)
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, PhotoFiles.primaryIndex(source), nil) as? [CFString: Any]
        let rawOrientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let orientation = (1...8).contains(rawOrientation) ? rawOrientation : 1

        guard let imageColorSpace = image.colorSpace else {
            throw CorrectionError.unsupportedColorSpace(sourceURL)
        }
        guard !PhotoFiles.isHDR(imageColorSpace) else { throw CorrectionError.highDynamicRange(sourceURL) }

        // RGB sources use their embedded profile; without one they are assumed sRGB. Grayscale,
        // CMYK, Lab and indexed sources are converted to sRGB by Core Graphics while decoding,
        // using their own profile, and then go through the same transform.
        var interpretation: SourceInterpretation
        var embeddedICC: Data?
        switch imageColorSpace.model {
        case .rgb where imageColorSpace.numberOfComponents == 3:
            embeddedICC = imageColorSpace.copyICCData() as Data?
            // ImageIO reports an sRGB colour space (and profile name) even for files that carry
            // no profile at all, so a really untagged JPEG/PNG cannot be told from a tagged sRGB
            // one: both are, correctly, treated as sRGB. "Assumed" is therefore reported only
            // when no ICC data is available for an RGB colour space.
            interpretation = embeddedICC == nil ? .assumedSRGB : .embeddedProfile
        case .monochrome, .cmyk, .lab, .indexed, .XYZ:
            interpretation = .convertedToSRGB
        default:
            throw CorrectionError.unsupportedColorSpace(sourceURL)
        }
        let decodeSpace: CGColorSpace
        if interpretation != .embeddedProfile || forceSRGB {
            if forceSRGB && interpretation == .embeddedProfile { interpretation = .convertedToSRGB }
            embeddedICC = nil
            decodeSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        } else {
            decodeSpace = imageColorSpace
        }

        if image.height > 0, image.width > maximumPixelCount / image.height { throw CorrectionError.tooManyPixels(sourceURL) }
        try validateDimensions(width: image.width, height: image.height)
        var width = image.width
        var height = image.height
        if let maxDimension, max(width, height) > maxDimension {
            let scale = Double(maxDimension) / Double(max(width, height))
            width = max(1, Int((Double(width) * scale).rounded()))
            height = max(1, Int((Double(height) * scale).rounded()))
        }
        let sourceBytesPerRow = width * 8

        // 16 bits per component (8 bytes/pixel, RGBX) so that 16-bit and linear sources keep
        // their precision.
        var pixels = Data(count: sourceBytesPerRow * height)
        let contextCreated = pixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let context = CGContext(
                data: rawBuffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 16,
                bytesPerRow: sourceBytesPerRow,
                space: decodeSpace,
                bitmapInfo: CGBitmapInfo.byteOrder16Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            ) else {
                return false
            }
            context.interpolationQuality = .high
            // Transparent areas (PNG/TIFF with alpha) are composited on white, the
            // sensible background for a print, instead of on black.
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard contextCreated else { throw CorrectionError.bitmapContext }

        return LoadedSource(
            pixels: pixels, width: width, height: height, orientation: orientation,
            embeddedICC: embeddedICC, interpretation: interpretation,
            dpi: resolution(from: properties),
            profileName: properties?[kCGImagePropertyProfileName] as? String,
            colorModel: properties?[kCGImagePropertyColorModel] as? String
        )
    }

    /// The decoded pixels converted to sRGB by the system colour engine (ColorSync), as decoding
    /// the file again with `forceSRGB` would, without the second decode and on every core: the
    /// image is converted in horizontal strips at once (the conversion is per pixel, so the
    /// strips do not change the result). A source without a profile is returned as it is.
    static func convertedToSRGB(_ loaded: LoadedSource, strips requested: Int? = nil) throws -> LoadedSource {
        guard let iccData = loaded.embeddedICC else { return loaded }
        guard let sourceSpace = CGColorSpace(iccData: iccData as CFData),
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { throw CorrectionError.bitmapContext }
        let width = loaded.width, height = loaded.height, bytesPerRow = width * 8
        let bitmapInfo = CGBitmapInfo.byteOrder16Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        let strips = max(1, min(requested ?? ProcessInfo.processInfo.activeProcessorCount, height))
        let rowsPerStrip = (height + strips - 1) / strips
        var output = Data(count: bytesPerRow * height)
        let failed = CancellationFlag()
        loaded.pixels.withUnsafeBytes { sourceRaw in
            output.withUnsafeMutableBytes { outputRaw in
                guard let sourceStart = sourceRaw.baseAddress, let outputStart = outputRaw.baseAddress else { failed.set(); return }
                // Each strip reads and writes only its own rows; both buffers outlive concurrentPerform,
                // and each strip's image is drawn (and released) before its iteration ends.
                nonisolated(unsafe) let source = sourceStart
                nonisolated(unsafe) let destination = outputStart
                DispatchQueue.concurrentPerform(iterations: strips) { strip in
                    let top = strip * rowsPerStrip
                    let rows = min(rowsPerStrip, height - top)
                    guard rows > 0 else { return }
                    // An image over the strip's own rows (no copy, nothing else read).
                    guard let provider = CGDataProvider(dataInfo: nil, data: source + top * bytesPerRow, size: rows * bytesPerRow,
                                                        releaseData: { _, _, _ in }),
                          let part = CGImage(width: width, height: rows, bitsPerComponent: 16, bitsPerPixel: 64,
                                             bytesPerRow: bytesPerRow, space: sourceSpace, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                                             provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
                          let context = CGContext(data: destination + top * bytesPerRow, width: width, height: rows,
                                                  bitsPerComponent: 16, bytesPerRow: bytesPerRow, space: sRGB, bitmapInfo: bitmapInfo)
                    else { failed.set(); return }
                    context.interpolationQuality = .none
                    context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: rows))
                }
            }
        }
        if failed.isSet { throw CorrectionError.bitmapContext }
        return LoadedSource(
            pixels: output, width: width, height: height, orientation: loaded.orientation,
            embeddedICC: nil, interpretation: .convertedToSRGB, dpi: loaded.dpi,
            profileName: loaded.profileName, colorModel: loaded.colorModel
        )
    }

    // MARK: Photo adjustments

    /// The working space of the adjustments (wide gamut, gamma 2.2).
    static let workingICC: Data = {
        var size = 0
        guard selphy_working_profile(nil, &size) == SELPHY_OK else { return Data() }
        var icc = Data(count: size)
        let status = icc.withUnsafeMutableBytes { selphy_working_profile($0.bindMemory(to: UInt8.self).baseAddress, &size) }
        return status == SELPHY_OK ? icc : Data()
    }()

    /// Applies the adjustments to a photo just decoded; without any, not a bit changes. From here on the photo is in the
    /// working space, and everything that follows (the printer conversion, the sRGB copy) reads it through that profile.
    static func adjust(_ loaded: inout LoadedSource, by adjustments: PhotoAdjustments) throws {
        guard !adjustments.isNone else { return }
        let lightness = try convertToWorkingSpace(&loaded)
        try adjust(&loaded, by: adjustments, meanLightness: lightness)
    }

    /// Converts the decoded pixels to the working space and returns the photo's mean L*, which the contrast turns around.
    static func convertToWorkingSpace(_ loaded: inout LoadedSource) throws -> Double {
        let transform = try ColorTransform(toWorkingSpaceFrom: loaded.embeddedICC)
        mapPixels(&loaded) { transform.apply16($0, to: $1, pixelCount: $2) }
        loaded.embeddedICC = workingICC
        return meanLightness(loaded)
    }

    /// Applies the adjustments to pixels already in the working space.
    static func adjust(_ working: inout LoadedSource, by adjustments: PhotoAdjustments, meanLightness: Double) throws {
        guard !adjustments.isNone else { return }
        let adjuster = try Adjuster(adjustments, meanLightness: meanLightness)
        mapPixels(&working) { adjuster.apply16($0, to: $1, pixelCount: $2) }
    }

    /// Owns a `selphy_adjuster`: immutable after creation, so shared across threads.
    private final class Adjuster: @unchecked Sendable {
        private let handle: OpaquePointer

        init(_ adjustments: PhotoAdjustments, meanLightness: Double) throws {
            var values = adjustments.coreValue
            var created: OpaquePointer?
            let status = selphy_adjuster_create(&values, meanLightness, &created)
            guard status == SELPHY_OK, let created else {
                throw CorrectionError.transformCreation(String(cString: selphy_status_message(status)))
            }
            handle = created
        }

        deinit { selphy_adjuster_free(handle) }

        func apply16(_ input: UnsafePointer<UInt16>, to output: UnsafeMutablePointer<UInt16>, pixelCount: Int) {
            selphy_adjuster_apply_rgb16(handle, input, output, pixelCount)
        }
    }

    /// From about half a million pixels spread over the photo: the same, to a few hundredths, for the reduced preview
    /// and for the whole photo.
    private static func meanLightness(_ working: LoadedSource) -> Double {
        let step = max(1, Int((Double(working.width * working.height) / 500_000).squareRoot()))
        var sample: [UInt16] = []
        sample.reserveCapacity((working.width / step + 1) * (working.height / step + 1) * 3)
        working.pixels.withUnsafeBytes { raw in
            for y in stride(from: 0, to: working.height, by: step) {
                for x in stride(from: 0, to: working.width, by: step) {
                    let offset = (y * working.width + x) * 8
                    for channel in 0..<3 {
                        sample.append(UInt16(bigEndian: raw.loadUnaligned(fromByteOffset: offset + channel * 2, as: UInt16.self)))
                    }
                }
            }
        }
        return selphy_working_mean_lightness(sample, sample.count / 3)
    }

    /// Replaces the RGB values of a decoded photo with those `convert` makes of them (packed, native byte order), in
    /// blocks of rows on every core. The pixels are changed in place: a second full-size buffer is made only when they
    /// are shared (the preview keeps them in memory).
    private static func mapPixels(_ loaded: inout LoadedSource,
                                  _ convert: @Sendable (UnsafePointer<UInt16>, UnsafeMutablePointer<UInt16>, Int) -> Void) {
        let width = loaded.width, height = loaded.height
        let rowsPerBlock = max(1, 65_536 / width)
        let blockCount = (height + rowsPerBlock - 1) / rowsPerBlock
        loaded.pixels.withUnsafeMutableBytes { raw in
            guard let start = raw.baseAddress else { return }
            // Each block reads and writes only its own rows, and the buffer outlives concurrentPerform.
            nonisolated(unsafe) let base = start
            DispatchQueue.concurrentPerform(iterations: blockCount) { block in
                let first = block * rowsPerBlock * width
                let count = min(rowsPerBlock, height - block * rowsPerBlock) * width
                let input = UnsafeMutablePointer<UInt16>.allocate(capacity: count * 3)
                let output = UnsafeMutablePointer<UInt16>.allocate(capacity: count * 3)
                defer {
                    input.deallocate()
                    output.deallocate()
                }
                for i in 0..<count {
                    let pixel = base + (first + i) * 8
                    for channel in 0..<3 {
                        input[i * 3 + channel] = UInt16(bigEndian: pixel.loadUnaligned(fromByteOffset: channel * 2, as: UInt16.self))
                    }
                }
                convert(input, output, count)
                for i in 0..<count {
                    let pixel = base + (first + i) * 8
                    for channel in 0..<3 {
                        pixel.storeBytes(of: output[i * 3 + channel].bigEndian, toByteOffset: channel * 2, as: UInt16.self)
                    }
                }
            }
        }
    }

    /// Wraps oriented 8-bit RGBX pixels (alpha byte ignored) into a CGImage.
    static func makeImage(rgbx: Data, width: Int, height: Int, colorSpace: CGColorSpace) throws -> CGImage {
        guard rgbx.count == width * height * 4,
              let provider = CGDataProvider(data: rgbx as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Big.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            throw CorrectionError.bitmapContext
        }
        return image
    }

    @discardableResult
    private static func correct(
        sourceURL: URL,
        outputURL: URL,
        printerICC: Data,
        intent: RenderingIntent,
        blackPointCompensation: Bool,
        adjustments: PhotoAdjustments,
        transformCache: inout [Data: ColorTransform]
    ) throws -> CorrectedPhoto {
        var loaded = try loadSource(from: sourceURL)
        try adjust(&loaded, by: adjustments)

        let cacheKey = loaded.embeddedICC ?? Data()
        let transform: ColorTransform
        if let cached = transformCache[cacheKey] {
            transform = cached
        } else {
            transform = try ColorTransform(
                sourceICC: loaded.embeddedICC,
                printerICC: printerICC,
                intent: intent,
                blackPointCompensation: blackPointCompensation
            )
            transformCache[cacheKey] = transform
        }

        let (outputWidth, outputHeight) = orientedSize(width: loaded.width, height: loaded.height, orientation: loaded.orientation)

        // EXIF orientation is applied while the converted pixels are written, at full precision.
        let correctedPixels = try convertRGBX16Pixels(
            loaded.pixels,
            width: loaded.width,
            height: loaded.height,
            transform: transform,
            orientation: loaded.orientation
        )
        let orientation = loaded.orientation
        let sourceDPI = loaded.dpi
        let interpretation = loaded.interpretation
        loaded = LoadedSource(pixels: Data(), width: 0, height: 0, orientation: 1, embeddedICC: nil, interpretation: interpretation, dpi: nil, profileName: nil, colorModel: nil)

        // Deliberately re-tag the corrected numeric RGB values as sRGB. The
        // SELPHY has a fixed internal color pipeline; the profile is used to
        // pre-adjust its expected input values, not installed in the printer.
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let correctedImage = try makeImage(rgbx: correctedPixels, width: outputWidth, height: outputHeight, colorSpace: sRGB)

        // Always PNG, lossless: the prints are made from these copies, and a precision pre-correction
        // must not be followed by a lossy codec. JPEG is for the copies saved (ExportService).
        var encodingOptions: [CFString: Any] = [:]
        // The orientation is already applied, so the resolution axes follow the rotation.
        // A source without resolution metadata gets none (nothing is invented).
        if let dpi = sourceDPI {
            let swapped = orientation >= 5
            encodingOptions[kCGImagePropertyDPIWidth] = swapped ? dpi.height : dpi.width
            encodingOptions[kCGImagePropertyDPIHeight] = swapped ? dpi.width : dpi.height
        }
        return CorrectedPhoto(image: correctedImage, outputURL: outputURL, type: .png,
                              options: encodingOptions as CFDictionary, interpretation: interpretation)
    }

    /// The first error of the copy writer (set on its queue, read after waiting for it).
    private final class WriteFailure: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Error?
        var error: Error? {
            get { lock.withLock { stored } }
            set { lock.withLock { if stored == nil { stored = newValue } } }
        }
    }

    /// A corrected photo ready to be written (see the pipeline in `prepareCopies`). Immutable
    /// once made: the image, its file and how it is encoded.
    struct CorrectedPhoto: @unchecked Sendable {
        let image: CGImage
        let outputURL: URL
        let type: UTType
        let options: CFDictionary
        let interpretation: SourceInterpretation

        func write() throws {
            guard let destination = CGImageDestinationCreateWithURL(outputURL as CFURL, type.identifier as CFString, 1, nil) else {
                throw CorrectionError.imageEncoding(outputURL)
            }
            CGImageDestinationAddImage(destination, image, options)
            guard CGImageDestinationFinalize(destination) else {
                throw CorrectionError.imageEncoding(outputURL)
            }
        }
    }

    /// Resolution from the source metadata, if present and sensible.
    private static func resolution(from properties: [CFString: Any]?) -> (width: Double, height: Double)? {
        guard let width = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue,
              let height = (properties?[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue,
              width.isFinite, height.isFinite, width > 0, height > 0 else {
            return nil
        }
        return (width, height)
    }

    /// Rejects empty or oversized images before any buffer is allocated.
    static func validateDimensions(width: Int, height: Int) throws {
        guard width > 0, height > 0,
              width <= Int.max / 8,
              height <= Int.max / (width * 8),
              width <= maximumPixelCount / height else {
            throw CorrectionError.bitmapContext
        }
    }

    /// Size after applying an EXIF orientation (5-8 swap the axes).
    static func orientedSize(width: Int, height: Int, orientation: Int) -> (width: Int, height: Int) {
        orientation >= 5 && orientation <= 8 ? (height, width) : (width, height)
    }

    /// Where source pixel (sx, sy) lands in the oriented output, as a pixel index
    /// `base + sx * xStride + sy * yStride`. EXIF values: 1 none, 2 mirror horizontally,
    /// 3 rotate 180, 4 mirror vertically, 5 transpose, 6 rotate 90 CW, 7 transverse, 8 rotate 90 CCW.
    static func orientationMapping(width w: Int, height h: Int, orientation: Int) -> (base: Int, xStride: Int, yStride: Int) {
        switch orientation {
        case 2: return (w - 1, -1, w)
        case 3: return (w * h - 1, -1, -w)
        case 4: return ((h - 1) * w, 1, -w)
        case 5: return (0, h, 1)
        case 6: return (h - 1, h, -1)
        case 7: return (w * h - 1, -h, -1)
        case 8: return ((w - 1) * h, -h, 1)
        default: return (0, 1, w)
        }
    }

    /// Applies the colour transform (none: just repack and orient) to a 16-bit big-endian RGBX Core Graphics buffer
    /// (8 bytes/pixel, the fourth component is padding) and returns 8-bit RGBX
    /// (4 bytes/pixel) with the EXIF orientation applied. Blocks of rows are converted in
    /// parallel (the transform is thread-safe: no cache, no shared scratch); each 16-bit
    /// result is rounded to 8 bits once. Internal so tests can check the buffer handling
    /// without image encoding.
    static func convertRGBX16Pixels(
        _ sourcePixels: Data,
        width: Int,
        height: Int,
        transform: ColorTransform?,
        orientation: Int = 1
    ) throws -> Data {
        try validateDimensions(width: width, height: height)
        guard sourcePixels.count == width * height * 8 else {
            throw CorrectionError.bitmapContext
        }

        let mapping = orientationMapping(width: width, height: height, orientation: orientation)
        let rowsPerBlock = max(1, 65_536 / width)
        let blockCount = (height + rowsPerBlock - 1) / rowsPerBlock
        var output = Data(count: width * height * 4)
        sourcePixels.withUnsafeBytes { sourceRaw in
            output.withUnsafeMutableBytes { outputRaw in
                guard let sourceStart = sourceRaw.baseAddress,
                      let outputBase = outputRaw.baseAddress else { return }
                // Each block reads its own rows and writes its own pixels: no overlap between
                // the concurrent iterations, and the buffers outlive concurrentPerform.
                nonisolated(unsafe) let sourceBase = sourceStart
                nonisolated(unsafe) let destination = outputBase.assumingMemoryBound(to: UInt8.self)
                DispatchQueue.concurrentPerform(iterations: blockCount) { block in
                    let firstRow = block * rowsPerBlock
                    let rows = min(rowsPerBlock, height - firstRow)
                    let pixelCount = rows * width
                    let input = UnsafeMutablePointer<UInt16>.allocate(capacity: pixelCount * 3)
                    let converted = UnsafeMutablePointer<UInt16>.allocate(capacity: pixelCount * 3)
                    defer {
                        input.deallocate()
                        converted.deallocate()
                    }
                    for row in 0..<rows {
                        let rowBase = sourceBase + (firstRow + row) * width * 8
                        let target = input + row * width * 3
                        for x in 0..<width {
                            let offset = x * 8
                            target[x * 3] = UInt16(bigEndian: rowBase.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                            target[x * 3 + 1] = UInt16(bigEndian: rowBase.loadUnaligned(fromByteOffset: offset + 2, as: UInt16.self))
                            target[x * 3 + 2] = UInt16(bigEndian: rowBase.loadUnaligned(fromByteOffset: offset + 4, as: UInt16.self))
                        }
                    }
                    if let transform {
                        transform.apply16(input, to: converted, pixelCount: pixelCount)
                    } else {
                        // No colour transform: only repack to 8 bit and orient.
                        converted.update(from: input, count: pixelCount * 3)
                    }
                    for row in 0..<rows {
                        let sy = firstRow + row
                        for x in 0..<width {
                            let index = mapping.base + x * mapping.xStride + sy * mapping.yStride
                            let pixel = destination + index * 4
                            let value = converted + (row * width + x) * 3
                            pixel[0] = UInt8((UInt32(value[0]) * 255 + 32767) / 65535)
                            pixel[1] = UInt8((UInt32(value[1]) * 255 + 32767) / 65535)
                            pixel[2] = UInt8((UInt32(value[2]) * 255 + 32767) / 65535)
                            pixel[3] = 0
                        }
                    }
                }
            }
        }
        return output
    }

    /// Name of the subfolder that holds the sessions in a folder chosen by the user.
    static let temporarySubfolderName = "\(AppEdition.current.appName) temporary"

    /// Where the sessions live: a subfolder of the chosen folder, or of the system temporary folder.
    static func sessionRoot(in parent: URL?) -> URL {
        if let parent { return parent.appendingPathComponent(temporarySubfolderName, isDirectory: true) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("SELPHYCP1500Print", isDirectory: true)
    }

    static func makeSessionFolder(in parent: URL? = nil, now: Date = Date()) throws -> URL {
        let root = sessionRoot(in: parent)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // Remove abandoned sessions older than one day. Only the app's own session folders (named
        // with a UUID) inside its own subfolder are removed: never source photos, never anything
        // else the user keeps in a folder they chose.
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            let cutoff = now.addingTimeInterval(-24 * 60 * 60)
            for entry in entries where UUID(uuidString: entry.lastPathComponent) != nil {
                let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
                guard values?.isDirectory == true else { continue }
                let modified = values?.contentModificationDate ?? .distantPast
                if modified < cutoff {
                    try? FileManager.default.removeItem(at: entry)
                }
            }
        }

        let session = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: false)
        return session
    }
}

extension RenderingIntent {
    var coreValue: selphy_intent {
        switch self {
        case .perceptual: SELPHY_INTENT_PERCEPTUAL
        case .relativeColorimetric: SELPHY_INTENT_RELATIVE_COLORIMETRIC
        case .saturation: SELPHY_INTENT_SATURATION
        }
    }
}
