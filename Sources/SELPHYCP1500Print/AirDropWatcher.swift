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
    /// Whether a new file is still being decided (growing, empty, or waiting for its mark): then
    /// the folder is looked at every couple of seconds whatever the change notifications say.
    var isDeciding: Bool { !pending.isEmpty }
    /// Whether a file was delivered by AirDrop (tests replace it).
    private let deliveredByAirDrop: (URL) -> Bool

    /// Every entry seen so far (those present at the start included) and still there, by path.
    private var seen: Set<String> = []
    /// New files not decided yet: their size at the last scan and since when it has not changed.
    private var pending: [String: (size: Int, since: Date)] = [:]
    /// New photos first seen empty: AirDrop creates what it receives empty and fills it later
    /// (owner's rule, 2026-12-08: a new empty photo file is an AirDrop transfer). They are
    /// followed for as long as the app is open and handed over once complete and marked by AirDrop
    /// (the mark checked right before, as a second safety).
    private var bornEmpty: Set<String> = []

    /// When the watch started: what was in a folder before is not new, even when it is first listed
    /// later (`listing` skips the folders not changed lately).
    private let started: Date
    /// Whether what is already in the folder is known: not while it could not be listed yet.
    private var knowsWhatWasThere: Bool

    /// How long a complete photo without the AirDrop mark is looked at again before it is left
    /// alone: macOS can mark it a moment after it is written.
    static let markWait: TimeInterval = 120

    init(folder: URL, started: Date = Date(), deliveredByAirDrop: @escaping (URL) -> Bool = { AirDropWatcher.isFromAirDrop($0) }) {
        self.folder = folder
        self.started = started
        self.deliveredByAirDrop = deliveredByAirDrop
        let there = Self.listing(of: folder)
        knowsWhatWasThere = there != nil
        seen = Set((there ?? []).map(\.path))
    }

    /// The photos that arrived with AirDrop since the last scan and are complete.
    ///
    /// AirDrop first creates the received file empty and without its quarantine mark, then fills
    /// it (seen on the owner's Mac, 2026-12-08): an empty file is only waited for, as long as it
    /// takes; a file is decided once it is not empty and its size did not change since the
    /// previous scan, and a photo is handed over only with the AirDrop mark. A photo first seen
    /// empty is an AirDrop transfer in progress: it is followed, mark included, as long as the app
    /// is open; any other photo gets `markWait` seconds for its mark before it is left alone.
    mutating func scan(now: Date = Date()) -> [URL] {
        var ready: [URL] = []
        // The folder is listed once per scan (Downloads can hold thousands of items).
        let listed = Self.listing(of: folder)
        lastScanReadable = listed != nil
        if let listed, !knowsWhatWasThere {
            // The folder answers only now (a disk just connected): what it holds was there before.
            knowsWhatWasThere = true
            seen = Set(listed.map(\.path))
            return []
        }
        if let listed {
            // A file that went away before it was decided is no longer waited for.
            let present = Set(listed.map(\.path))
            pending = pending.filter { present.contains($0.key) }
            bornEmpty = bornEmpty.filter { present.contains($0) }
            // One that was deleted or moved away is forgotten: a photo received later under the same
            // name is new. (A folder not changed lately is not listed, but its files are still there.)
            seen = seen.filter { present.contains($0) || FileManager.default.fileExists(atPath: $0) }
        }
        for url in listed ?? [] where !seen.contains(url.path) {
            let path = url.path
            if pending[path] == nil, let added = Self.dateAdded(url), added < started.addingTimeInterval(-1) {
                seen.insert(path)
                continue
            }
            let size = Self.size(of: url)
            if size == 0 && pending[path] == nil && PhotoImport.isSupported(url) { bornEmpty.insert(path) }
            guard let last = pending[path], last.size == size, size > 0 else {
                if pending[path]?.size != size { pending[path] = (size, now) }
                continue
            }
            let photo = PhotoImport.isSupported(url)
            let airDrop = photo && deliveredByAirDrop(url)
            let waited = now.timeIntervalSince(last.since)
            let keepWaiting = photo && !airDrop && (bornEmpty.contains(path) || waited < Self.markWait)
            if keepWaiting { continue }
            seen.insert(path)
            pending[path] = nil
            bornEmpty.remove(path)
            Self.log.info("New file \(url.lastPathComponent, privacy: .public), \(size) bytes, photo \(photo), AirDrop \(airDrop), quarantine \(Self.quarantine(of: url) ?? "none", privacy: .public)")
            if airDrop { ready.append(url) }
        }
        return ready.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// The files of `folder`, and those one level down in the folders changed in the last ten
    /// minutes (AirDrop can put several items received together into a folder of their own).
    /// Hidden files and partial downloads are skipped.
    static func entries(in folder: URL, now: Date = Date()) -> [URL] {
        listing(of: folder, now: now) ?? []
    }

    /// The same, nil when the folder cannot be listed.
    static func listing(of folder: URL, now: Date = Date()) -> [URL]? {
        let files = FileManager.default
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let top = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: options) else {
            return nil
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

    /// When the file was put in its folder; nil where the disk does not say.
    private static func dateAdded(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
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

    /// Whether a scan is needed now: the folder changed, a file is being decided, or the slow
    /// safety check is due (changes inside a subfolder are not notified).
    static func shouldScan(changed: Bool, deciding: Bool, lastScan: Date, now: Date = Date()) -> Bool {
        changed || deciding || now.timeIntervalSince(lastScan) >= safetyInterval
    }

    /// The safety check when nothing was notified.
    static let safetyInterval: TimeInterval = 30

    /// The user's own Downloads folder (not the sandbox container's), to start the folder chooser there.
    static var userDownloads: URL {
        if let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: home), isDirectory: true).appendingPathComponent("Downloads", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }
}

/// Tells when the entries of a folder change (files added, removed or renamed), from the kernel's
/// notifications (kqueue): the AirDrop watch lists the folder only then, instead of every two
/// seconds. If the folder cannot be watched, every check reports a change (listing as before).
final class FolderChanges: @unchecked Sendable {
    private let lock = NSLock()
    private var changed = true
    private let source: DispatchSourceFileSystemObject?

    init(folder: URL) {
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { source = nil; return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .link],
                                                               queue: .global(qos: .utility))
        self.source = source
        source.setEventHandler { [weak self] in self?.mark() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit { source?.cancel() }

    var isWatching: Bool { source != nil }

    private func mark() { lock.withLock { changed = true } }

    /// Whether the folder changed since the last call (always true when it cannot be watched).
    func consume() -> Bool {
        guard source != nil else { return true }
        return lock.withLock {
            defer { changed = false }
            return changed
        }
    }
}
