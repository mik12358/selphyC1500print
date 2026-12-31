import Foundation
import UniformTypeIdentifiers

/// What the app and its Share extension agree on about the photos they take in: which files are
/// photos the app reads, and how a photo that another app only lends for a moment (Photos,
/// Safari, the Share extension's own temporary files) is copied into a folder of the app's own.
///
/// No AppKit here: the Share extension links this library too. The originals are only ever read.
public enum PhotoImport {
    /// The file name extensions of the photos the app reads.
    public static let fileExtensions: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "jxl", "heic", "heif", "avif", "webp"]

    /// The same formats as content types (for the Open panel). JPEG XL and AVIF are skipped if the
    /// system does not know them.
    public static let contentTypes: [UTType] =
        [.heic, .heif, UTType("public.avif"), UTType("public.jpeg-xl"), .jpeg, .png, .tiff, .webP].compactMap { $0 }

    /// The identifiers declared in the app's Info.plist (document types), checked by the tests.
    public static let contentTypeIdentifiers: [String] =
        ["public.heic", "public.heif", "public.avif", "public.jpeg-xl", "public.jpeg", "public.png", "public.tiff", "org.webmproject.webp"]

    /// A file on disk of one of those formats (a picture dragged from a web page can come as its address).
    public static func isSupported(_ url: URL) -> Bool {
        url.isFileURL && fileExtensions.contains(url.pathExtension.lowercased())
    }

    /// The type to ask a sharing app for: the first type it offers (apps list their best
    /// representation first) that is one of the app's photo formats, or nil if none is.
    public static func preferredType(among offered: [UTType]) -> UTType? {
        offered.first { type in contentTypes.contains { type == $0 || type.conforms(to: $0) } }
    }

    /// A file name for a shared photo: the name the sharing app suggests (without any path), with
    /// the extension of the format actually received; "Photo" when there is no usable name.
    public static func fileName(suggested: String?, type: UTType) -> String {
        let ext = type.preferredFilenameExtension ?? "jpg"
        var base = (suggested ?? "").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasPrefix(".") { base.removeFirst() }
        let current = (base as NSString).pathExtension.lowercased()
        if !current.isEmpty, fileExtensions.contains(current) || current == ext {
            base = (base as NSString).deletingPathExtension
        }
        if base.isEmpty { base = "Photo" }
        return base + "." + ext
    }

    /// Copies `source` into `folder` under `name` and returns the copy. The original is only read.
    /// A file of that name with the very same content is reused (sharing the same photo twice
    /// gives the same file, so it is not listed twice); a different one is never overwritten: the
    /// copy gets a numbered name instead ("Photo 2.jpg"). Safe when several copies into the same
    /// folder run at once (the PhotoPrism downloads): a name taken meanwhile by another copy is
    /// passed over.
    public static func copy(_ source: URL, named name: String, into folder: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var number = 1
        while true {
            let candidate = folder.appendingPathComponent(number == 1 ? name : "\(base) \(number)" + (ext.isEmpty ? "" : ".\(ext)"))
            if !files.fileExists(atPath: candidate.path) {
                do {
                    try files.copyItem(at: source, to: candidate)
                    return candidate
                } catch CocoaError.fileWriteFileExists {
                    // Another copy took the name between the look and the copy: the next name.
                    number += 1
                    continue
                }
            }
            if files.contentsEqual(atPath: candidate.path, andPath: source.path) { return candidate }
            number += 1
        }
    }

    /// Removes what is in `folder` (the app's own copies), except for the files named in `kept`.
    public static func empty(_ folder: URL, keeping kept: Set<String>) {
        let files = FileManager.default
        guard let items = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for item in items where !kept.contains(item.lastPathComponent) { try? files.removeItem(at: item) }
    }

    /// Removes the folders in `folder` not changed for `age` seconds: the Share extension's copies of
    /// earlier shares, which the app copied at once and the system never removes.
    public static func removeOldFolders(in folder: URL, olderThan age: TimeInterval = 3600, now: Date = Date()) {
        let files = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey]
        guard let items = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        for item in items {
            guard let values = try? item.resourceValues(forKeys: keys), values.isDirectory == true,
                  let changed = values.contentModificationDate, now.timeIntervalSince(changed) > age else { continue }
            try? files.removeItem(at: item)
        }
    }

    /// Whether a file handed to the app is only lent: it lives in a temporary folder or in another
    /// app's container (where the Share extension and the apps that share photos put them) and can
    /// disappear at any moment, so the app works on its own copy. A photo in the user's folders
    /// (Downloads, where AirDrop puts what it receives, Pictures, Desktop, an external disk) is
    /// used where it is, read-only, as when it is dropped on the window. Files already in
    /// `ownFolder` are the app's own copies.
    public static func isLent(_ url: URL, ownFolder: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let own = ownFolder.standardizedFileURL.resolvingSymlinksInPath().path
        if path.hasPrefix(own.hasSuffix("/") ? own : own + "/") { return false }
        let temporary = ["/private/var/folders/", "/var/folders/", "/private/tmp/", "/tmp/"]
        if temporary.contains(where: { path.hasPrefix($0) }) { return true }
        return path.contains("/Library/Containers/") || path.contains("/Library/Group Containers/")
    }
}
