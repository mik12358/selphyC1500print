import Foundation
import Synchronization

/// The colours of frames, captions and postmarks as the printer needs them (1.4).
///
/// The frames are designed in sRGB. They go through the same LittleCMS conversion as the photos
/// (the printer profile, the rendering intent and black point compensation of the copies), once,
/// on the finished drawing of the frame and before the photo is pasted: the photo is already
/// corrected and its pixels are never touched. Paper white stays pure white (no ink).
///
/// For the preview the converted values go on through the printer's own model, as the preview of
/// the photo does, so that a frame's colour the printer cannot reach is shown as it will print.
final class FrameColours: Sendable, Equatable {
    enum Purpose: Hashable, Sendable {
        /// The device values sent to the printer.
        case print
        /// Their expected appearance, as sRGB, with the preview's options.
        case preview(paperWhite: Bool, monitorBlack: Bool)
    }

    private struct Key: Hashable, Sendable {
        var profile: Data
        var intent: RenderingIntent
        var blackPointCompensation: Bool
        var purpose: Purpose
    }

    private let key: Key
    private let correction: ColorCorrectionService.ColorTransform
    private let proof: PreviewService.PreviewTransform?

    /// The last ones made: building a transform takes much longer than using it.
    private static let recent = Mutex<[FrameColours]>([])

    static func == (a: FrameColours, b: FrameColours) -> Bool { a.key == b.key }

    static func make(printerICC: Data, intent: RenderingIntent, blackPointCompensation: Bool, purpose: Purpose) throws -> FrameColours {
        let key = Key(profile: ContentDigest.of(printerICC), intent: intent, blackPointCompensation: blackPointCompensation, purpose: purpose)
        if let made = recent.withLock({ $0.first { $0.key == key } }) { return made }
        let colours = try FrameColours(key: key, printerICC: printerICC)
        recent.withLock { $0 = Array(([colours] + $0).prefix(4)) }
        return colours
    }

    private init(key: Key, printerICC: Data) throws {
        self.key = key
        correction = try ColorCorrectionService.ColorTransform(sourceICC: nil, printerICC: printerICC, intent: key.intent,
                                                               blackPointCompensation: key.blackPointCompensation)
        switch key.purpose {
        case .print:
            proof = nil
        case .preview(let paperWhite, let monitorBlack):
            proof = try PreviewService.PreviewTransform(printerICC: printerICC, displayICC: nil, simulatePaperWhite: paperWhite,
                                                        blackPointCompensation: monitorBlack)
        }
    }

    /// Converts a drawing, every pixel of it. Frames are mostly flat: of each run of equal pixels
    /// only one is converted.
    func convert(_ bitmap: inout PrintRaster.Bitmap) {
        let count = bitmap.width * bitmap.height
        guard count > 0 else { return }
        var colours: [UInt8] = []
        var lengths: [Int32] = []
        bitmap.pixels.withUnsafeBufferPointer { pixels in
            var previous = -1
            for index in 0..<count {
                let i = index * 4
                let value = Int(pixels[i]) << 16 | Int(pixels[i + 1]) << 8 | Int(pixels[i + 2])
                if value == previous {
                    lengths[lengths.count - 1] += 1
                } else {
                    colours.append(pixels[i]); colours.append(pixels[i + 1]); colours.append(pixels[i + 2])
                    lengths.append(1)
                    previous = value
                }
            }
        }
        var converted = correction.apply8(colours)
        if let proof { converted = proof.apply8(converted) }
        bitmap.pixels.withUnsafeMutableBufferPointer { pixels in
            var i = 0
            for (run, length) in lengths.enumerated() {
                let r = converted[run * 3], g = converted[run * 3 + 1], b = converted[run * 3 + 2]
                for _ in 0..<length {
                    pixels[i] = r; pixels[i + 1] = g; pixels[i + 2] = b
                    i += 4
                }
            }
        }
    }
}
