import Foundation
import Observation
import ImageIO
import Security
import PhotoImport
import PhotoPrismClient

typealias PhotoPrismAlbumOrder = PhotoPrismCatalogue.Order

/// Where the PhotoPrism app password is kept: the Keychain in the app, memory in the tests.
protocol PhotoPrismSecrets: AnyObject, Sendable {
    func appPassword() -> String?
    func setAppPassword(_ password: String?) throws
}

/// The app password in the user's login Keychain (a generic password of this app).
final class KeychainSecrets: PhotoPrismSecrets, @unchecked Sendable {
    static let shared = KeychainSecrets()
    private let service = "it.spinolo.selphycp1500print.photoprism"
    private let account = "app password"

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    func appPassword() -> String? {
        var search = query
        search[kSecReturnData] = true
        search[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func setAppPassword(_ password: String?) throws {
        SecItemDelete(query as CFDictionary)
        guard let password, !password.isEmpty else { return }
        var item = query
        item[kSecValueData] = Data(password.utf8)
        item[kSecAttrLabel] = "SELPHY CP1500 Print – PhotoPrism"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: (SecCopyErrorMessageString(status, nil) as String?) ?? "\(status)"])
        }
    }
}

/// The app password kept in memory only (tests).
final class MemorySecrets: PhotoPrismSecrets, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    init(_ password: String? = nil) { stored = password }

    func appPassword() -> String? { lock.withLock { stored } }
    func setAppPassword(_ password: String?) throws { lock.withLock { stored = password?.isEmpty == true ? nil : password } }
}

/// The user's PhotoPrism library as the main window browses it (1.3): the albums with their
/// covers and dates, the photos of the album chosen, the photos marked for printing (a temporary
/// tag, for this session only) and the originals downloaded to print. Read only: nothing is ever
/// changed on the server.
@MainActor
@Observable
final class PhotoPrismLibrary {
    enum Connection: Equatable {
        /// No address or no app password in Settings.
        case notSet
        case connecting
        case connected(version: String)
        case failed(String)
    }

    /// What the photo grid shows.
    enum Browse: Hashable {
        /// Every photo of the library.
        case all
        /// The photos marked, from every album.
        case marked
        case album(String)
    }

    private let settings: AppSettings
    let secrets: PhotoPrismSecrets
    private let session: URLSession
    /// Where the album dates and thumbnails are kept, and the originals downloaded.
    let cacheFolder: URL

    private(set) var connection: Connection = .notSet
    private(set) var client: PhotoPrismClient?
    private(set) var config: PhotoPrismConfig?
    private(set) var catalogue = PhotoPrismCatalogue()
    /// While the album dates are read: done and total.
    private(set) var datesRead: (done: Int, total: Int)?
    var albumSearch = ""

    var browse: Browse? {
        didSet { if browse != oldValue { photosTask?.cancel(); photos = []; photosError = nil; showMarkedOnly = false; loadPhotos() } }
    }
    private(set) var photos: [PhotoPrismPhoto] = []
    private(set) var isLoadingPhotos = false
    private(set) var photosError: String?
    /// In the photo grid: only the photos marked among those of the album.
    var showMarkedOnly = false

    /// The photos marked, in the order they were marked.
    private(set) var marked: [PhotoPrismPhoto] = []
    private var markedIDs: Set<String> = []

    /// Downloading the originals: done and total.
    private(set) var downloadProgress: (done: Int, total: Int)?
    /// The originals downloaded in this session, by photo (the same photo is not downloaded twice).
    private var downloaded: [String: URL] = [:]

    private var connectTask: Task<Void, Never>?
    private var photosTask: Task<Void, Never>?
    let thumbnails: PhotoPrismThumbnails

    init(settings: AppSettings, secrets: PhotoPrismSecrets = KeychainSecrets.shared, session: URLSession = .shared,
         cacheFolder: URL = PhotoPrismLibrary.defaultCacheFolder) {
        self.settings = settings
        self.secrets = secrets
        self.session = session
        self.cacheFolder = cacheFolder
        thumbnails = PhotoPrismThumbnails(folder: cacheFolder.appendingPathComponent("Thumbnails", isDirectory: true))
    }

    nonisolated static var defaultCacheFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("PhotoPrism", isDirectory: true)
    }

    /// The originals downloaded to print: emptied at every launch, like the photos received
    /// (the list of the previous session is gone).
    var downloadFolder: URL { cacheFolder.appendingPathComponent("Originals", isDirectory: true) }

    func clearDownloads() {
        try? FileManager.default.removeItem(at: downloadFolder)
        downloaded = [:]
    }

    /// The formats the app reads: a RAW original is printed from PhotoPrism's JPEG.
    nonisolated static let readable = PhotoImport.fileExtensions

    // MARK: Connecting

    /// Whether an address and an app password are set.
    var isConfigured: Bool { !settings.photoPrismAddress.isEmpty && secrets.appPassword() != nil }

    /// Connects (or connects again after a change in Settings): reads the tokens and the albums,
    /// then the dates of the albums that need them, in the background.
    func connect() {
        connectTask?.cancel()
        photosTask?.cancel()
        client = nil
        config = nil
        guard let password = secrets.appPassword(), !settings.photoPrismAddress.isEmpty else {
            connection = .notSet
            return
        }
        let root: URL
        switch PhotoPrismAddress.check(settings.photoPrismAddress) {
        case .success(let url): root = url
        case .failure(let error):
            connection = .failed(Self.describe(error))
            return
        }
        let client = PhotoPrismClient(root: root, appPassword: password, session: session)
        connection = .connecting
        connectTask = Task {
            do {
                let config = try await client.config()
                let albums = try await client.allAlbums()
                guard !Task.isCancelled else { return }
                self.client = client
                self.config = config
                var catalogue = loadDates(for: root)
                catalogue.albums = albums
                catalogue.dropMissing()
                self.catalogue = catalogue
                connection = .connected(version: config.version)
                if case .album(let uid) = browse, !albums.contains(where: { $0.uid == uid }) { browse = .all }
                if browse == nil { browse = .all } else { loadPhotos() }
                await readAlbumDates(client: client, root: root)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                connection = .failed(Self.describe(error))
            }
        }
    }

    /// Connects when shown for the first time, or again after a failure.
    func connectIfNeeded() {
        switch connection {
        case .notSet, .failed: if isConfigured { connect() } else { connection = .notSet }
        case .connecting, .connected: break
        }
    }

    /// Reads the albums again (new albums, new photos).
    func refresh() { connect() }

    /// What a test of the address and password found.
    enum TestOutcome: Equatable {
        case connected(version: String, albums: Int)
        case failed(String)
    }

    /// Checks the address and password given in Settings: what the server answered.
    static func test(address: String, password: String, session: URLSession = .shared) async -> TestOutcome {
        guard !password.isEmpty else { return .failed(describe(PhotoPrismError.noPassword)) }
        switch PhotoPrismAddress.check(address) {
        case .failure(let error): return .failed(describe(error))
        case .success(let root):
            let client = PhotoPrismClient(root: root, appPassword: password, session: session)
            do {
                guard try await client.status() else { return .failed(tr("The server answered, but it is not a PhotoPrism ready to use.")) }
                let config = try await client.config()
                let albums = try await client.allAlbums()
                return .connected(version: config.version, albums: albums.count)
            } catch {
                return .failed(describe(error))
            }
        }
    }

    /// The date of each album that needs one (new or changed), six at a time; kept on disk.
    private func readAlbumDates(client: PhotoPrismClient, root: URL) async {
        let needed = catalogue.albumsNeedingDates
        guard !needed.isEmpty else { return }
        datesRead = (0, needed.count)
        defer { datesRead = nil }
        var index = 0
        await withTaskGroup(of: (album: PhotoPrismAlbum, read: Bool, date: Date?).self) { group in
            func next() {
                guard index < needed.count else { return }
                let album = needed[index]
                index += 1
                group.addTask {
                    // A failure is not kept: the date is read again at the next connection.
                    do { return (album, true, try await client.newestPhotoDate(album: album.uid)) } catch { return (album, false, nil) }
                }
            }
            for _ in 0..<min(6, needed.count) { next() }
            var done = 0
            while let result = await group.next() {
                if Task.isCancelled { group.cancelAll(); return }
                if result.read { catalogue.setDate(result.date, for: result.album) }
                done += 1
                datesRead = (done, needed.count)
                next()
            }
        }
        saveDates(for: root)
    }

    private func datesFile(for root: URL) -> URL {
        let name = root.absoluteString.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        return cacheFolder.appendingPathComponent("Album dates \(name).json")
    }

    private func loadDates(for root: URL) -> PhotoPrismCatalogue {
        guard let data = try? Data(contentsOf: datesFile(for: root)),
              let dates = try? JSONDecoder().decode([String: PhotoPrismCatalogue.DateEntry].self, from: data) else { return PhotoPrismCatalogue() }
        return PhotoPrismCatalogue(dates: dates)
    }

    private func saveDates(for root: URL) {
        try? FileManager.default.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(catalogue.dates) { try? data.write(to: datesFile(for: root), options: .atomic) }
    }

    // MARK: Albums and photos

    /// The albums to list in the sidebar.
    var listedAlbums: [PhotoPrismAlbum] { catalogue.listed(search: albumSearch, order: settings.photoPrismAlbumOrder) }

    func date(of album: PhotoPrismAlbum) -> Date? { catalogue.date(of: album) }

    func album(_ uid: String) -> PhotoPrismAlbum? { catalogue.albums.first { $0.uid == uid } }

    var photoOrder: PhotoPrismPhotoOrder { settings.photoPrismNewestFirst ? .newest : .oldest }

    /// The photos to show, by day.
    var shownGroups: [PhotoPrismDayGroup] {
        let shown = browse == .marked ? marked : (showMarkedOnly ? photos.filter { markedIDs.contains($0.uid) } : photos)
        return PhotoPrismDayGroup.grouped(shown, order: photoOrder)
    }

    /// Reads the photos of what is browsed (the marked ones are already here).
    func loadPhotos() {
        photosTask?.cancel()
        guard let client, let browse, browse != .marked else { isLoadingPhotos = false; return }
        let album: String? = if case .album(let uid) = browse { uid } else { nil }
        isLoadingPhotos = true
        photosError = nil
        let order = photoOrder
        photosTask = Task {
            do {
                let photos = try await client.allPhotos(album: album, order: order)
                guard !Task.isCancelled, self.browse == browse else { return }
                self.photos = photos
                isLoadingPhotos = false
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                photosError = Self.describe(error)
                isLoadingPhotos = false
            }
        }
    }

    // MARK: Marks

    func isMarked(_ photo: PhotoPrismPhoto) -> Bool { markedIDs.contains(photo.uid) }

    func toggleMark(_ photo: PhotoPrismPhoto) {
        if markedIDs.remove(photo.uid) != nil {
            marked.removeAll { $0.uid == photo.uid }
        } else {
            markedIDs.insert(photo.uid)
            marked.append(photo)
        }
    }

    /// Marks every photo of `photos`, or takes the mark off them all when they are all marked.
    func toggleMarks(_ photos: [PhotoPrismPhoto]) {
        if photos.allSatisfy(isMarked) {
            let ids = Set(photos.map(\.uid))
            markedIDs.subtract(ids)
            marked.removeAll { ids.contains($0.uid) }
        } else {
            for photo in photos where !isMarked(photo) { toggleMark(photo) }
        }
    }

    func clearMarks() {
        marked = []
        markedIDs = []
        if browse == .marked { showMarkedOnly = false }
    }

    // MARK: Downloading

    /// Downloads the file to print of each photo (the original, or PhotoPrism's JPEG of a RAW)
    /// into the app's own folder, in the order they were taken; the files, and how many photos had
    /// none the app can read. A download token refused (the server restarted) is read again once.
    func download(_ photos: [PhotoPrismPhoto]) async throws -> (files: [URL], skipped: Int) {
        guard let client, var config else { throw PhotoPrismError.unreachable(tr("Not connected.")) }
        let ordered = photos.sorted { ($0.takenDate ?? .distantFuture, $0.uid) < ($1.takenDate ?? .distantFuture, $1.uid) }
        var files: [URL] = [], skipped = 0
        downloadProgress = (0, ordered.count)
        defer { downloadProgress = nil }
        try FileManager.default.createDirectory(at: downloadFolder, withIntermediateDirectories: true)
        for (index, photo) in ordered.enumerated() {
            try Task.checkCancellation()
            if let done = downloaded[photo.uid], FileManager.default.fileExists(atPath: done.path) {
                files.append(done)
            } else if let file = photo.printFile(readable: Self.readable) {
                let location: URL
                do {
                    location = try await client.download(client.downloadURL(hash: file.hash, downloadToken: config.downloadToken))
                } catch PhotoPrismError.forbidden, PhotoPrismError.unauthorized {
                    config = try await client.config()
                    self.config = config
                    location = try await client.download(client.downloadURL(hash: file.hash, downloadToken: config.downloadToken))
                }
                defer { try? FileManager.default.removeItem(at: location) }
                let copy = try PhotoImport.copy(location, named: file.fileName, into: downloadFolder)
                downloaded[photo.uid] = copy
                files.append(copy)
            } else {
                skipped += 1
            }
            downloadProgress = (index + 1, ordered.count)
        }
        return (files, skipped)
    }

    /// Takes the marks off photos that were added to the list.
    func unmark(_ photos: [PhotoPrismPhoto]) {
        let ids = Set(photos.map(\.uid))
        markedIDs.subtract(ids)
        marked.removeAll { ids.contains($0.uid) }
    }

    // MARK: Messages

    /// A sentence for the user.
    static func describe(_ error: Error) -> String {
        guard let error = error as? PhotoPrismError else { return error.localizedDescription }
        switch error {
        case .badAddress: return tr("The address cannot be read: write it as in the browser, e.g. http://192.168.1.110:2342.")
        case .notLocal: return tr("Only a PhotoPrism on your local network can be used (an address such as 192.168.x.x, 10.x.x.x or a .local name).")
        case .noPassword: return tr("Enter the app password created in PhotoPrism.")
        case .unreachable(let reason): return trf("The server cannot be reached: %@", reason)
        case .timedOut: return tr("The server did not answer in time.")
        case .unauthorized: return tr("PhotoPrism refused the app password (401): it may be wrong, expired or revoked.")
        case .forbidden: return tr("PhotoPrism refused access (403): create the app password with full access, not WebDAV only.")
        case .http(let status): return trf("PhotoPrism answered with an error (HTTP %d).", status)
        case .invalidResponse: return tr("The answer is not one of PhotoPrism: check the address and the port.")
        }
    }
}

/// The thumbnails of the PhotoPrism photos and album covers: in memory, and on disk in the app's
/// caches (at most `limit` bytes; the least recently used go first).
final class PhotoPrismThumbnails: @unchecked Sendable {
    let folder: URL
    let limit: Int
    private let memory = NSCache<NSString, CGImage>()
    private let gate = Gate(width: 6)

    init(folder: URL, limit: Int = 300 * 1024 * 1024) {
        self.folder = folder
        self.limit = limit
        memory.countLimit = 600
    }

    func cached(_ key: String) -> CGImage? { memory.object(forKey: key as NSString) }

    /// The thumbnail at `url`, saved as `key` (hash and size): from memory, from disk, or from the server.
    func image(key: String, url: URL, client: PhotoPrismClient) async -> CGImage? {
        if let image = memory.object(forKey: key as NSString) { return image }
        let file = folder.appendingPathComponent(key + ".jpg")
        if let data = try? Data(contentsOf: file), let image = Self.decode(data) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            memory.setObject(image, forKey: key as NSString)
            return image
        }
        await gate.enter()
        defer { Task { await gate.leave() } }
        guard !Task.isCancelled, let data = try? await client.data(at: url), let image = Self.decode(data) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1920,
                                        kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Removes the least recently used thumbnails until the folder is under the limit.
    func trim() {
        let files = FileManager.default
        guard let items = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return }
        var entries = items.compactMap { url -> (URL, Date, Int)? in
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
            return (url, values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
        }
        var total = entries.reduce(0) { $0 + $1.2 }
        entries.sort { $0.1 < $1.1 }
        for (url, _, size) in entries where total > limit {
            try? files.removeItem(at: url)
            total -= size
        }
    }

    /// At most `width` downloads at a time.
    actor Gate {
        private let width: Int
        private var running = 0
        private var waiting: [CheckedContinuation<Void, Never>] = []

        init(width: Int) { self.width = width }

        func enter() async {
            if running < width { running += 1; return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func leave() {
            if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() }
        }
    }
}
