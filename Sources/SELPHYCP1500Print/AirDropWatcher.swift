import Foundation
import OSLog
import PhotoImport

/// Watches the folder AirDrop saves to (Downloads) while the app is open, and hands over the
/// photos that arrive there with AirDrop (option in Settings, off by default). Only photos that
/// arrive after the watch starts, only those AirDrop delivered (see `isFromAirDrop`), and only
/// once each: the other downloads and the files already there are left alone. Nothing in the
/// folder is moved, renamed or deleted: the photos are read where they are, as with Open With.
///
/// A value with no timer of its own: the main window calls `scan()` every couple of seconds.
struct AirDropWatcher {
    /// `log stream --predicate 'subsystem == "it.spinolo.selphycp1500print"'` shows what it sees.
    static let log = Logger(subsystem: "it.spinolo.selphycp1500print", category: "AirDrop")

    let folder: URL
    /// Whether the folder could be listed at the last scan.
    private(set) var lastScanReadable = true
    var seenCount: Int { seen.count }
    /// Whether a file was delivered by AirDrop (tests replace it).
    private let deliveredByAirDrop: (URL) -> Bool

    /// Every entry seen so far (those present at the start included), by path.
    private var seen: Set<String> = []
    /// New photos with their size at the last scan: handed over once the size stops changing.
    private var growing: [String: Int] = [:]

    init(folder: URL, deliveredByAirDrop: @escaping (URL) -> Bool = { AirDropWatcher.isFromAirDrop($0) }) {
        self.folder = folder
        self.deliveredByAirDrop = deliveredByAirDrop
        seen = Set(Self.entries(in: folder).map(\.path))
    }

    /// The photos that arrived with AirDrop since the last scan and are complete.
    mutating func scan() -> [URL] {
        var ready: [URL] = []
        lastScanReadable = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
        for url in Self.entries(in: folder) where !seen.contains(url.path) {
            let size = Self.size(of: url)
            if let last = growing[url.path], last == size {
                seen.insert(url.path)
                growing[url.path] = nil
                let photo = PhotoImport.isSupported(url)
                let airDrop = photo && deliveredByAirDrop(url)
                Self.log.info("New file \(url.lastPathComponent, privacy: .public), \(size) bytes, photo \(photo), AirDrop \(airDrop), quarantine \(Self.quarantine(of: url) ?? "none", privacy: .public)")
                if airDrop { ready.append(url) }
            } else {
                growing[url.path] = size
            }
        }
        return ready.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// The files of `folder`, and those one level down in the folders changed in the last ten
    /// minutes (AirDrop can put several items received together into a folder of their own).
    /// Hidden files and partial downloads are skipped.
    static func entries(in folder: URL, now: Date = Date()) -> [URL] {
        let files = FileManager.default
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let top = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: options) else {
            return []
        }
        var result: [URL] = []
        for url in top where !["download", "crdownload", "part"].contains(url.pathExtension.lowercased()) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                guard let changed = values?.contentModificationDate, now.timeIntervalSince(changed) < 600 else { continue }
                let inner = (try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: options)) ?? []
                result += inner.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true }
            } else {
                result.append(url)
            }
        }
        return result
    }

    private static func size(of url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
    }

    /// macOS marks what AirDrop receives with a quarantine attribute whose agent is the sharing
    /// service ("sharingd"); a browser download names the browser instead.
    static func isFromAirDrop(_ url: URL) -> Bool {
        isFromAirDrop(quarantine: quarantine(of: url))
    }

    /// The quarantine value is "flags;time;agent;identifier".
    static func isFromAirDrop(quarantine: String?) -> Bool {
        guard let quarantine else { return false }
        let fields = quarantine.split(separator: ";", omittingEmptySubsequences: false)
        guard fields.count > 2 else { return false }
        let agent = fields[2].lowercased()
        return agent.contains("sharingd") || agent.contains("airdrop")
    }

    static func quarantine(of url: URL) -> String? {
        url.withUnsafeFileSystemRepresentation { path -> String? in
            guard let path else { return nil }
            let name = "com.apple.quarantine"
            let length = getxattr(path, name, nil, 0, 0, 0)
            guard length > 0 else { return nil }
            var buffer = [UInt8](repeating: 0, count: length)
            guard getxattr(path, name, &buffer, length, 0, 0) == length else { return nil }
            return String(decoding: buffer, as: UTF8.self)
        }
    }

    /// The user's own Downloads folder (not the sandbox container's), to start the folder chooser there.
    static var userDownloads: URL {
        if let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: home), isDirectory: true).appendingPathComponent("Downloads", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }
}
