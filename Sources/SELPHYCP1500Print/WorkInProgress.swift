import AppKit
import Foundation
import Observation
import SwiftUI

/// The work in progress as it is written on disk (1.4): the photos of the list with what was
/// typed and chosen for each, the photo on screen and the places on the sheets.
struct SavedWork: Codable, Equatable, Sendable {
    struct Photo: Codable, Equatable, Sendable {
        /// Where the photo is: a security-scoped bookmark of a file of the user's, or the name of
        /// a copy in the app's own folder of received photos or of originals from PhotoPrism or Immich.
        var bookmark: Data?
        var received: String?
        var downloaded: String?
        var downloadedImmich: String?
        var caption: String?
        var place: String?
        /// The frame of its own, if any (`SheetStyle`).
        var frame: String?
        /// Where its crop lies with *Fill the paper*, when moved from the middle.
        var cropX: Double?
        var cropY: Double?
        /// The PhotoPrism photo it was downloaded from, and the date PhotoPrism gives it.
        var photoPrism: String?
        /// The same for a photo from Immich.
        var immich: String?
        var date: Date?
        /// Left out of the print for now (2.1.1); absent: printed.
        var leftOut: Bool?
        /// With *Repeat each photo*, its own number of copies on its sheet (2.2); absent: the common one.
        var copies: Int?
        /// Its adjustments (2.3); absent: none.
        var adjustments: PhotoAdjustments?
        /// Its last test sheet (2.3); absent: none, or one that cannot be read.
        var testSheet: Lenient<TestSheet>?
    }

    static let currentVersion = 1

    var version = SavedWork.currentVersion
    var photos: [Photo] = []
    /// The photo on screen, by its number in the list.
    var selected: Int?
    /// The places of the sheets, by photo number (nil: an empty place), and how many a sheet has.
    var places: [Int?] = []
    var perSheet = 1
    /// The sheets with a number of photos of their own (2.2; nil in it: the common one); absent: none.
    var ownCounts: [Int?]?
}

/// A value that is left out when it cannot be read, instead of making everything around it unreadable.
struct Lenient<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var value: Value?

    init(value: Value) { self.value = value }
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value { try container.encode(value) } else { try container.encodeNil() }
    }
}

/// Everything the main window has to find again, as it is now.
struct WorkSnapshot: Equatable, Sendable {
    struct Photo: Equatable, Sendable {
        var url: URL
        var caption = ""
        var place = ""
        var frame: SheetStyle?
        var crop: CropPosition?
        var photoPrism: String?
        /// The same for a photo from Immich.
        var immich: String?
        var date: Date?
        /// In the list, but left out of the print for now.
        var isLeftOut = false
        /// With *Repeat each photo*, its own number of copies on its sheet.
        var copiesPerSheet: SheetLayout?
        var adjustments = PhotoAdjustments.none
        var testSheet: TestSheet?
    }

    var photos: [Photo] = []
    var selected: URL?
    var arrangement = SheetArrangement()

    /// The photos of the last session as they come back to a window where some (`opened`) have been opened
    /// from outside meanwhile: those too with all that belongs to them, but to be printed, as just asked.
    func photos(returningTo opened: Set<URL>) -> [Photo] {
        photos.map { photo in
            guard opened.contains(photo.url) else { return photo }
            var photo = photo
            photo.isLeftOut = false
            return photo
        }
    }
}

/// Runs `action` on the main thread at each notification, for as long as it is kept. (An `isolated
/// deinit` in the class that observes would need a macOS later than 14.)
private final class NotificationObserver {
    private let token: any NSObjectProtocol

    init(_ name: Notification.Name, _ action: @escaping @Sendable () -> Void) {
        token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in action() }
    }

    deinit { NotificationCenter.default.removeObserver(token) }
}

/// Keeps the work in progress between launches (1.4, on by default: Settings > General): the
/// list of photos is written shortly after every change and found again when the app opens.
///
/// The originals are never copied: a bookmark gives the sandboxed app access to them again. The
/// file is read at launch before the caches are emptied (so that the copies still in the list
/// stay); the bookmarks are resolved in the background, with no dialog and without mounting
/// anything, for a limited time: a photo that cannot be found then is left out, and the window
/// is usable meanwhile.
@MainActor
final class WorkInProgress {
    /// What was found again.
    struct Restored: Equatable, Sendable {
        var snapshot = WorkSnapshot()
        /// How many photos of the last session could not be found.
        var missing = 0
    }

    private let settings: AppSettings
    private let file: URL
    private let receivedFolder: URL
    private let downloadFolder: URL
    private let immichFolder: URL?
    /// The work of the last session, until it is restored.
    private var saved: SavedWork?
    /// Nothing is written before the work of the last session is back.
    private(set) var isRestored = false
    private var latest: WorkSnapshot?
    /// The work as last known, for a main window opened again while the app is running.
    private(set) var current = WorkSnapshot()
    private var bookmarks: [URL: Data] = [:]
    private var writing: Task<Void, Never>?
    private var quitting: NotificationObserver?

    /// In the app's own (sandbox) Application Support.
    nonisolated static var defaultFile: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Work in progress.json")
    }

    /// `startEmpty`: the list of the last session is not wanted this time (Shift held at launch).
    init(settings: AppSettings, file: URL = WorkInProgress.defaultFile, receivedFolder: URL, downloadFolder: URL,
         immichFolder: URL? = nil, startEmpty: Bool = false) {
        self.settings = settings
        self.file = file
        self.receivedFolder = receivedFolder
        self.downloadFolder = downloadFolder
        self.immichFolder = immichFolder
        if settings.reopenWork, !startEmpty, let data = try? Data(contentsOf: file),
           let work = try? JSONDecoder().decode(SavedWork.self, from: data), work.version == SavedWork.currentVersion {
            saved = work
        }
        quitting = NotificationObserver(NSApplication.willTerminateNotification) { [weak self] in
            MainActor.assumeIsolated { self?.writeNow() }
        }
    }

    /// The app's own copies still in the list (file names): not to be removed at launch.
    var keptReceived: Set<String> { Set(saved?.photos.compactMap(\.received) ?? []) }
    var keptDownloads: Set<String> { Set(saved?.photos.compactMap(\.downloaded) ?? []) }
    var keptImmichDownloads: Set<String> { Set(saved?.photos.compactMap(\.downloadedImmich) ?? []) }

    // MARK: Finding it again

    /// The work of the last session, once: the photos that can be read now, in their order, with
    /// what belongs to each. Waits at most `limit` for disks that do not answer.
    func restore(limit: Duration = .seconds(15)) async -> Restored {
        guard !isRestored else { return Restored() }
        defer { isRestored = true; saved = nil }
        guard let saved, !saved.photos.isEmpty else { return Restored() }
        // The window may be closed meanwhile, which cancels this task: the wait goes on all the same (a
        // cancelled sleep returns at once), and the list is there for the next window.
        let pause: @Sendable () async -> Void = { await Task.detached { try? await Task.sleep(for: .milliseconds(20)) }.value }
        let found = FoundPhotos()
        let photos = saved.photos, received = receivedFolder, downloads = downloadFolder, immich = immichFolder
        // On a thread of its own: a disk that does not answer must not hold one of Swift's.
        DispatchQueue.global(qos: .userInitiated).async {
            for (index, photo) in photos.enumerated() {
                if let place = Self.locate(photo, received: received, downloads: downloads, immich: immich) { found.add(place, at: index) }
            }
            found.finish()
        }
        let end = ContinuousClock.now + limit
        while !found.isFinished, ContinuousClock.now < end { await pause() }
        let restored = assemble(saved, found: found.places)
        current = restored.snapshot
        return restored
    }

    /// Where a photo is now, if it can be read (a file in the Trash counts as deleted).
    nonisolated private static func locate(_ photo: SavedWork.Photo, received: URL, downloads: URL,
                                           immich: URL?) -> (url: URL, stale: Bool)? {
        if let name = photo.received ?? photo.downloaded ?? photo.downloadedImmich {
            // A name only, never a path.
            guard !name.contains("/"),
                  let folder = photo.received != nil ? received : photo.downloaded != nil ? downloads : immich else { return nil }
            let url = folder.appendingPathComponent(name)
            return FileManager.default.isReadableFile(atPath: url.path) ? (url, false) : nil
        }
        guard let data = photo.bookmark else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: Bookmarks.launchResolution, relativeTo: nil, bookmarkDataIsStale: &stale),
              !url.pathComponents.contains(".Trash"), !url.pathComponents.contains(".Trashes"),
              url.withSecurityScope({ FileManager.default.isReadableFile(atPath: $0.path) }) else { return nil }
        return (url, stale)
    }

    private func assemble(_ saved: SavedWork, found: [Int: (url: URL, stale: Bool)]) -> Restored {
        var result = Restored()
        var urls: [Int: URL] = [:]
        var seen = Set<URL>()
        for (index, photo) in saved.photos.enumerated() {
            guard let place = found[index] else { result.missing += 1; continue }
            guard seen.insert(place.url).inserted else { continue }
            urls[index] = place.url
            if let data = photo.bookmark, !place.stale { bookmarks[place.url] = data }
            var crop: CropPosition?
            if let x = photo.cropX, let y = photo.cropY { crop = CropPosition(x: x, y: y) }
            result.snapshot.photos.append(WorkSnapshot.Photo(
                url: place.url, caption: photo.caption ?? "", place: photo.place ?? "", frame: photo.frame.flatMap(SheetStyle.init(rawValue:)),
                crop: crop, photoPrism: photo.photoPrism, immich: photo.immich, date: photo.date,
                isLeftOut: photo.leftOut ?? false, copiesPerSheet: photo.copies.flatMap(SheetLayout.init(rawValue:)),
                adjustments: photo.adjustments ?? PhotoAdjustments.none, testSheet: photo.testSheet?.value))
        }
        result.snapshot.selected = saved.selected.flatMap { urls[$0] }
        result.snapshot.arrangement = SheetArrangement(places: saved.places.map { $0.flatMap { urls[$0] } }, perSheet: saved.perSheet,
                                                       ownCounts: saved.ownCounts ?? [])
        if saved.places.isEmpty, result.snapshot.arrangement.hasOwnCounts {
            // The numbers belong to the sheets of the whole list: those of the photos not found go with them.
            let list = saved.photos.indices.map { urls[$0] ?? URL(fileURLWithPath: "/not found/\($0)") }
            result.snapshot.arrangement = result.snapshot.arrangement.without(Set(list).subtracting(urls.values), from: list)
        }
        return result
    }

    // MARK: Keeping it

    /// The work as it is now: written shortly after (a newer one within that time replaces it).
    func note(_ snapshot: WorkSnapshot) {
        guard isRestored else { return }
        latest = snapshot
        current = snapshot
        writing?.cancel()
        writing = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            // The bookmarks of the photos just added are made off the main thread.
            let missing = settings.reopenWork ? withoutBookmark(snapshot) : []
            if !missing.isEmpty {
                let made = await Task.detached(priority: .utility) { missing.map { ($0, Self.bookmark(of: $0)) } }.value
                for (url, data) in made { bookmarks[url] = data }
            }
            guard !Task.isCancelled else { return }
            write(snapshot)
            latest = nil
        }
    }

    /// Writes what is still waiting (at quitting).
    func writeNow() {
        writing?.cancel()
        guard isRestored, let snapshot = latest else { return }
        if settings.reopenWork {
            for url in withoutBookmark(snapshot) { bookmarks[url] = Self.bookmark(of: url) }
        }
        write(snapshot)
        latest = nil
    }

    private func write(_ snapshot: WorkSnapshot) {
        // An empty list, or the option turned off: nothing is left on disk.
        guard settings.reopenWork, !snapshot.photos.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        guard let data = try? JSONEncoder().encode(savedForm(of: snapshot)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func savedForm(of snapshot: WorkSnapshot) -> SavedWork {
        var work = SavedWork()
        var own = ownFolders
        var numbers: [URL: Int] = [:]
        for photo in snapshot.photos {
            var entry = SavedWork.Photo()
            switch own.copy(photo.url) {
            case .received(let name): entry.received = name
            case .downloaded(let name): entry.downloaded = name
            case .immich(let name): entry.downloadedImmich = name
            case nil:
                guard let data = bookmarks[photo.url] else { continue }
                entry.bookmark = data
            }
            entry.caption = photo.caption.isEmpty ? nil : photo.caption
            entry.place = photo.place.isEmpty ? nil : photo.place
            entry.frame = photo.frame?.rawValue
            entry.cropX = photo.crop?.x
            entry.cropY = photo.crop?.y
            entry.photoPrism = photo.photoPrism
            entry.immich = photo.immich
            entry.date = photo.date
            entry.leftOut = photo.isLeftOut ? true : nil
            entry.copies = photo.copiesPerSheet?.rawValue
            entry.adjustments = photo.adjustments.isNone ? nil : photo.adjustments
            entry.testSheet = photo.testSheet.map { Lenient(value: $0) }
            numbers[photo.url] = work.photos.count
            work.photos.append(entry)
        }
        work.selected = snapshot.selected.flatMap { numbers[$0] }
        // A photo that cannot be kept (it has just been deleted, say) does not leave its sheet's number to others.
        let all = snapshot.photos.map(\.url)
        let arrangement = snapshot.arrangement.without(Set(all).subtracting(numbers.keys), from: all)
        work.places = arrangement.places.map { $0.flatMap { numbers[$0] } }
        work.perSheet = arrangement.perSheet
        work.ownCounts = arrangement.hasOwnCounts ? arrangement.ownCounts : nil
        return work
    }

    private func withoutBookmark(_ snapshot: WorkSnapshot) -> [URL] {
        var own = ownFolders
        return snapshot.photos.map(\.url).filter { bookmarks[$0] == nil && own.copy($0) == nil }
    }

    private enum OwnCopy { case received(String), downloaded(String), immich(String) }

    /// Tells the copies in the app's own folders from the user's files. Each folder is looked up on
    /// disk once for the whole list, not once per photo.
    private struct OwnFolders {
        let received: String
        let downloads: String
        let immich: String?
        private var known: [String: String] = [:]

        init(received: URL, downloads: URL, immich: URL?) {
            self.received = Self.path(received)
            self.downloads = Self.path(downloads)
            self.immich = immich.map(Self.path)
        }

        private static func path(_ folder: URL) -> String { folder.standardizedFileURL.resolvingSymlinksInPath().path }

        /// A photo that is a copy in one of the app's own folders.
        mutating func copy(_ url: URL) -> OwnCopy? {
            let folder = url.deletingLastPathComponent()
            let parent = known[folder.path] ?? Self.path(folder)
            known[folder.path] = parent
            if parent == received { return .received(url.lastPathComponent) }
            if parent == downloads { return .downloaded(url.lastPathComponent) }
            if let immich, parent == immich { return .immich(url.lastPathComponent) }
            return nil
        }
    }

    private var ownFolders: OwnFolders { OwnFolders(received: receivedFolder, downloads: downloadFolder, immich: immichFolder) }

    /// Read-only access to the photo at the next launch.
    nonisolated private static func bookmark(of url: URL) -> Data? {
        url.withSecurityScope {
            try? $0.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    }
}

/// The photos found so far by the thread that looks for them.
private final class FoundPhotos: @unchecked Sendable {
    private let lock = NSLock()
    private var found: [Int: (url: URL, stale: Bool)] = [:]
    private var finished = false

    func add(_ place: (url: URL, stale: Bool), at index: Int) { lock.withLock { found[index] = place } }
    func finish() { lock.withLock { finished = true } }
    var isFinished: Bool { lock.withLock { finished } }
    var places: [Int: (url: URL, stale: Bool)] { lock.withLock { found } }
}

/// Tells `WorkInProgress` of every change of the list and of what belongs to its photos. A view
/// of its own, so that typing a caption does not redraw the whole window.
struct WorkKeeper: View {
    @Environment(AppSettings.self) private var settings
    let work: WorkInProgress
    let photos: [URL]
    let selected: URL?
    let arrangement: SheetArrangement
    let copies: [URL: SheetLayout]
    let crops: [URL: CropPosition]
    let leftOut: Set<URL>
    /// The work of the last session is back: this one is written from now on.
    let isReady: Bool
    let serverUID: (URL, PhotoService) -> String?

    private struct Change: Equatable {
        var snapshot: WorkSnapshot
        var keeps: Bool
        var isReady: Bool
    }

    private var snapshot: WorkSnapshot {
        let captions = PhotoCaptions.shared, frames = PhotoFrames.shared, edits = PhotoEdits.shared
        return WorkSnapshot(photos: photos.map { url in
            let photoPrism = serverUID(url, .photoPrism), immich = serverUID(url, .immich)
            return WorkSnapshot.Photo(url: url, caption: captions.caption(for: url), place: captions.place(for: url),
                                      frame: frames.ownStyle(for: url), crop: crops[url], photoPrism: photoPrism, immich: immich,
                                      // Any other photo's date is read from its file.
                                      date: photoPrism == nil && immich == nil ? nil : captions.knownDate(for: url) ?? nil,
                                      isLeftOut: leftOut.contains(url), copiesPerSheet: copies[url],
                                      adjustments: edits.adjustments(of: url), testSheet: edits.testSheet(of: url))
        }, selected: selected, arrangement: arrangement)
    }

    var body: some View {
        let snapshot = self.snapshot
        Color.clear
            .onChange(of: Change(snapshot: snapshot, keeps: settings.reopenWork, isReady: isReady), initial: true) {
                // The empty list of a window just opened must not replace the one being brought back.
                if isReady { work.note(snapshot) }
            }
            .accessibilityHidden(true)
    }
}
