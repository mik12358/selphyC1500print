import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Saves corrected copies to a folder chosen by the user.
///
/// The generated copies live in a temporary folder that is cleaned after 24 hours. Saving copies
/// them to a place that is never cleaned. It only ever adds files: an existing file is never
/// overwritten or removed, and the source photos are never touched. The copies are PNG, which is what
/// is printed: the format chosen by the user is only that of the files saved.
enum ExportService {
    enum ExportError: LocalizedError {
        case notAFolder(URL)
        case copyFailed(URL, String)

        var errorDescription: String? {
            switch self {
            case .notAFolder(let url):
                return trf("The destination is not a usable folder: %@", url.lastPathComponent)
            case .copyFailed(let url, let detail):
                return trf("Unable to save %@: %@", url.lastPathComponent, detail)
            }
        }
    }

    /// The name of a photo's corrected copy: "<name>_SELPHY". A file name holds 255 UTF-16 units: a photo whose own
    /// name (counted decomposed, as some disks keep it) leaves no room for the ending, a number and the extension is cut.
    static func baseName(forCopyOf photo: URL) -> String {
        var room = 230
        let name = photo.deletingPathExtension().lastPathComponent.prefix { character in
            room -= String(character).decomposedStringWithCanonicalMapping.utf16.count
            return room >= 0
        }
        return name + "_SELPHY"
    }

    /// First URL in `folder` that does not exist yet: `name.ext`, then `name 2.ext`, `name 3.ext`...
    static func uniqueURL(in folder: URL, baseName: String, pathExtension: String) -> URL {
        var candidate = folder.appendingPathComponent(baseName).appendingPathExtension(pathExtension)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(baseName) \(counter)").appendingPathExtension(pathExtension)
            counter += 1
        }
        return candidate
    }

    /// Quality of the copies saved as JPEG.
    static let jpegQuality = 0.98

    /// Copies `copies` into `folder`, as JPEG if asked for, and returns the new files. If one copy fails, the copies made
    /// by this call are removed again (they are ours) and the error is thrown.
    static func save(copies: [URL], to folder: URL, as format: OutputFormat = .png) throws -> [URL] {
        let hasAccess = folder.startAccessingSecurityScopedResource()
        defer {
            if hasAccess { folder.stopAccessingSecurityScopedResource() }
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ExportError.notAFolder(folder)
        }

        var saved: [URL] = []
        for copy in copies {
            let target = uniqueURL(
                in: folder,
                baseName: copy.deletingPathExtension().lastPathComponent,
                pathExtension: format == .jpeg ? format.fileExtension : copy.pathExtension
            )
            do {
                if format == .jpeg { try writeJPEG(of: copy, to: target) } else { try FileManager.default.copyItem(at: copy, to: target) }
                saved.append(target)
            } catch {
                for created in saved { try? FileManager.default.removeItem(at: created) }
                throw ExportError.copyFailed(copy, error.localizedDescription)
            }
        }
        return saved
    }

    /// The same picture as a JPEG, with its colour tag and resolution. A file not finished does not stay.
    private static func writeJPEG(of copy: URL, to target: URL) throws {
        guard let source = CGImageSourceCreateWithURL(copy as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ColorCorrectionService.CorrectionError.imageEncoding(target)
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: target)
            throw ColorCorrectionService.CorrectionError.imageEncoding(target)
        }
    }
}
