import Foundation
import Observation
import ImageIO
import Security
import PhotoImport
import PhotoServerClient

typealias PhotoServerAlbumOrder = ServerCatalogue.Order

/// Where a server's app password or API key is kept: the Keychain in the app, memory in the tests.
protocol PhotoServerSecrets: AnyObject, Sendable {
    func appPassword() -> String?
    func setAppPassword(_ password: String?) throws
}

/// The app password or API key in the user's login Keychain (a generic password of this app, one
/// for each service).
final class KeychainSecrets: PhotoServerSecrets, Sendable {
    private let name: String
    private let service: String
    private let account: String

    init(_ service: PhotoService) {
        name = service.name
        switch service {
        case .photoPrism: (self.service, account) = ("\(AppEdition.current.identifier).photoprism", "app password")
        case .immich: (self.service, account) = ("\(AppEdition.current.identifier).immich", "API key")
        }
    }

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
        item[kSecAttrLabel] = "\(AppEdition.current.appName) – \(name)"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: (SecCopyErrorMessageString(status, nil) as String?) ?? "\(status)"])
        }
    }
}

/// The app password kept in memory only (tests).
final class MemorySecrets: PhotoServerSecrets, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    init(_ password: String? = nil) { stored = password }

    func appPassword() -> String? { lock.withLock { stored } }
    func setAppPassword(_ password: String?) throws { lock.withLock { stored = password?.isEmpty == true ? nil : password } }
}

/// The user's PhotoPrism or Immich library as the main window browses it: the albums with their
/// covers and dates, the photos of the album chosen, the photos marked for printing (a temporary
/// tag, for this session only) and the originals downloaded to print. Read only: nothing is ever
/// changed on the server.
@MainActor
@Observable
final class PhotoServerLibrary {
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

    let service: PhotoService
    private let settings: AppSettings
    private let secrets: PhotoServerSecrets
    /// Where the caption, place and date of the photos added are written.
    private let captions: PhotoCaptions
    private let session: URLSession
    /// Where the album dates and thumbnails are kept, and the originals downloaded.
    let cacheFolder: URL

    private(set) var connection: Connection = .notSet
    private(set) var server: (any PhotoServer)?
    /// Changes when the pictures must be asked for again (connected, or new tokens in their addresses).
    private(set) var thumbnailRevision = 0
    private(set) var catalogue = ServerCatalogue()
    /// The server the albums, photos and marks belong to.
    private var root: URL?
    /// While the album dates are read: done and total.
    private(set) var datesRead: (done: Int, total: Int)?
    var albumSearch = ""

    var browse: Browse? {
        didSet {
            guard browse != oldValue else { return }
            photosTask?.cancel()
            photos = []
            photosError = nil
            isLoadingPhotos = false
            showMarkedOnly = false
            loadPhotos()
        }
    }
    private(set) var photos: [ServerPhoto] = [] { didSet { regroup() } }
    private(set) var isLoadingPhotos = false
    private(set) var photosError: String?
    /// In the photo grid: only the photos marked among those of the album.
    var showMarkedOnly = false { didSet { if showMarkedOnly != oldValue { regroup() } } }
    /// The photos shown, by day: worked out when they change, not at every drawing (thousands
    /// of photos in *All photos*).
    private(set) var groups: [ServerDayGroup] = []

    /// The photos marked, in the order they were marked.
    private(set) var marked: [ServerPhoto] = []
    private var markedIDs: Set<String> = []

    /// Downloading the originals: done and total.
    private(set) var downloadProgress: (done: Int, total: Int)?
    /// The download under way (*Add to print*): kept here, not in the view, so that *Stop* still
    /// works after the sidebar was switched to the list and back.
    @ObservationIgnored var downloadTask: Task<Void, Never>?
    /// The originals downloaded in this session, by photo (the same photo is not downloaded twice,
    /// unless what prints of it changed on the server).
    private var downloaded: [String: Kept] = [:]
    /// The photo of every file downloaded, by its path (a photo edited on the server and added
    /// again has two).
    private var owners: [String: String] = [:]

    /// A file downloaded, and which version of the photo it is (nil: not known, from an earlier session).
    private struct Kept: Sendable {
        var url: URL
        var version: String?
    }

    /// The app password, read from the Keychain once (each read can ask the user's permission).
    @ObservationIgnored private var password: String??
    /// Changes when the app password is saved or removed (what the views observe).
    private var passwordRevision = 0

    private var connectTask: Task<Void, Never>?
    private var photosTask: Task<Void, Never>?
    /// Looking for new or removed photos and albums (`checkForChanges`); `checkGeneration` tells
    /// a check that a newer connection replaced it.
    private var checkTask: Task<Void, Never>?
    private var checkGeneration = 0
    /// What the library held at the last look (nil: not read yet).
    private var libraryMark: ServerLibraryMark?
    /// The photos shown changed on the server but could not be read again: the next look tries again.
    private(set) var photosAreStale = false
    /// How often the app looks for changes while the library is shown and the app is in front.
    static let checkInterval: Duration = .seconds(120)
    let thumbnails: PhotoServerThumbnails

    /// One session for every request to the servers: no shared cache (the app keeps the thumbnails).
    nonisolated static let session = ServerRequests.makeSession()

    init(service: PhotoService, settings: AppSettings, secrets: PhotoServerSecrets? = nil, session: URLSession = PhotoServerLibrary.session,
         cacheFolder: URL? = nil, captions: PhotoCaptions = .shared) {
        let cacheFolder = cacheFolder ?? Self.defaultCacheFolder(of: service)
        self.service = service
        self.settings = settings
        self.secrets = secrets ?? KeychainSecrets(service)
        self.captions = captions
        self.session = session
        self.cacheFolder = cacheFolder
        thumbnails = PhotoServerThumbnails(folder: cacheFolder.appendingPathComponent("Thumbnails", isDirectory: true))
    }

    nonisolated static func defaultCacheFolder(of service: PhotoService) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent(service.name, isDirectory: true)
    }

    /// The originals downloaded to print: emptied at every launch, like the photos received, of
    /// those no longer in the list.
    var downloadFolder: URL { cacheFolder.appendingPathComponent("Originals", isDirectory: true) }

    /// Empties the folder, except for the files named in `kept` (still in the list reopened).
    func clearDownloads(keeping kept: Set<String> = []) {
        PhotoImport.empty(downloadFolder, keeping: kept)
        downloaded = [:]
        owners = [:]
    }

    /// A file downloaded in an earlier session, back in the list: which photo it is.
    func adopt(_ file: URL, uid: String) { keep(Kept(url: file, version: nil), of: uid) }

    private func keep(_ file: Kept, of uid: String) {
        downloaded[uid] = file
        owners[file.url.standardizedFileURL.path] = uid
    }

    /// The server's photo a downloaded file belongs to (its UID), for the print history.
    func photoUID(of file: URL) -> String? {
        owners.isEmpty ? nil : owners[file.standardizedFileURL.path]
    }

    /// What prints of a photo, as it is now: another version is another file.
    nonisolated private static func version(_ file: ServerFile, of photo: ServerPhoto) -> String {
        "\(file.root) \(file.hash)" + (file.isEdited ? " \(photo.revision)" : "")
    }

    /// The formats the app reads: a RAW original is printed from the server's JPEG.
    nonisolated static let readable = PhotoImport.fileExtensions

    // MARK: The app password

    /// The app password kept in the Keychain, if any (never read while the service is turned off).
    var appPassword: String? {
        guard settings.uses(service) else { return nil }
        if let password { return password }
        let read = secrets.appPassword()
        password = .some(read)
        return read
    }

    var hasAppPassword: Bool {
        _ = passwordRevision
        return appPassword != nil
    }

    /// Keeps the app password in the Keychain (nil: removes it).
    func setAppPassword(_ new: String?) throws {
        defer { passwordRevision += 1 }
        do {
            try secrets.setAppPassword(new)
            password = .some(new?.isEmpty == true ? nil : new)
        } catch {
            // What the Keychain holds now is not known: read it again next time.
            password = nil
            throw error
        }
    }

    // MARK: Connecting

    /// Whether an address and an app password are set.
    var isConfigured: Bool { !settings.address(of: service).isEmpty && hasAppPassword }

    /// Connects (or connects again after a change in Settings): reads the tokens and the albums,
    /// then the dates of the albums that need them, in the background. Another server forgets the
    /// albums, photos and marks of the one before.
    func connect() {
        connectTask?.cancel()
        photosTask?.cancel()
        isLoadingPhotos = false   // the reading just stopped no longer clears it
        stopChecking()
        // A reading of album dates cut short leaves no progress behind (it no longer clears it).
        datesRead = nil
        server = nil
        guard settings.uses(service), let password = appPassword, !settings.address(of: service).isEmpty else {
            forgetServer()
            connection = .notSet
            return
        }
        let root: URL
        switch PhotoServerAddress.check(settings.address(of: service)) {
        case .success(let url): root = url
        case .failure(let error):
            forgetServer()
            connection = .failed(service.describe(error))
            return
        }
        if root != self.root { forgetServer() }
        self.root = root
        let server = service.server(root: root, secret: password, session: session)
        connection = .connecting
        connectTask = Task {
            do {
                let version = try await server.connect()
                let albums = try await server.allAlbums()
                guard !Task.isCancelled else { return }
                self.server = server
                thumbnailRevision += 1
                var catalogue = loadDates(for: root)
                catalogue.albums = albums
                catalogue.dropMissing()
                self.catalogue = catalogue
                libraryMark = try? await server.libraryMark()
                guard !Task.isCancelled else { return }
                connection = .connected(version: version)
                // An album gone from the server, or nothing browsed yet: All photos (setting it reads them).
                if case .album(let uid) = browse, !albums.contains(where: { $0.uid == uid }) {
                    browse = .all
                } else if browse == nil {
                    browse = .all
                } else {
                    loadPhotos()
                }
                await readAlbumDates(server: server, root: root)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                connection = .failed(service.describe(error))
            }
        }
    }

    /// The service turned off in Settings: every request under way stops, the albums and marks go,
    /// the password read from the Keychain is let go. The address, the password in the Keychain
    /// and the originals already downloaded stay.
    func turnOff() {
        downloadTask?.cancel()
        connectTask?.cancel()
        photosTask?.cancel()
        stopChecking()
        datesRead = nil
        server = nil
        password = nil
        forgetServer()
        connection = .notSet
    }

    private func forgetServer() {
        root = nil
        libraryMark = nil
        catalogue = ServerCatalogue()
        browse = nil
        photos = []
        marked = []
        markedIDs = []
        regroup()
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

    /// Whether a look for changes is under way.
    var isChecking: Bool { checkTask != nil }

    private func stopChecking() {
        checkTask?.cancel()
        checkTask = nil
        checkGeneration += 1
    }

    /// The app came to the front: looks for changes, or connects again after a failure (the
    /// server may be back).
    func becameActive() {
        switch connection {
        case .failed: connectIfNeeded()
        case .connected: checkForChanges()
        case .notSet, .connecting: break
        }
    }

    /// Looks, quietly, for photos and albums added, changed or removed on the server since the
    /// last look: a few light requests (what the library holds, the albums).
    /// Only what changed is read again: the albums' list and the dates of the albums changed,
    /// and the photos shown when their album (or, in *All photos*, the library) changed, which
    /// replace those on screen when read, keeping the marks and the place in the grid. A failure
    /// shows nothing: the next look tries again.
    func checkForChanges() {
        guard case .connected = connection, let server, let root, checkTask == nil,
              datesRead == nil, !isLoadingPhotos else { return }
        let generation = checkGeneration
        checkTask = Task {
            defer { if checkGeneration == generation { checkTask = nil } }
            guard let mark = try? await server.libraryMark(), !Task.isCancelled, checkGeneration == generation else { return }
            // Said once: before anything else can fail.
            if mark.thumbnailsMoved { thumbnailRevision += 1 }
            guard let albums = try? await server.allAlbums(),
                  !Task.isCancelled, checkGeneration == generation, self.root == root else { return }
            var reload = photosAreStale
            if albums != catalogue.albums {
                let before = Dictionary(catalogue.albums.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
                catalogue.albums = albums
                catalogue.dropMissing()
                if case .album(let uid) = browse {
                    if let now = albums.first(where: { $0.uid == uid }) {
                        if before[uid].map({ $0.updatedAt != now.updatedAt || $0.photoCount != now.photoCount }) ?? true { reload = true }
                    } else {
                        browse = .all   // the album is gone: every photo (setting it reads them)
                    }
                }
            }
            if browse == .all, mark != libraryMark { reload = true }
            libraryMark = mark
            if reload, !isLoadingPhotos { loadPhotos(quietly: true) }
            await readAlbumDates(server: server, root: root)
        }
    }

    /// What a test of the address and password found.
    enum TestOutcome: Equatable {
        case connected(version: String, albums: Int)
        case failed(String)
    }

    /// Checks the address and the password or key given in Settings: what the server answered.
    static func test(_ service: PhotoService, address: String, password: String, session: URLSession = PhotoServerLibrary.session) async -> TestOutcome {
        guard !password.isEmpty else { return .failed(service.describe(PhotoServerError.noPassword)) }
        switch PhotoServerAddress.check(address) {
        case .failure(let error): return .failed(service.describe(error))
        case .success(let root):
            let server = service.server(root: root, secret: password, session: session)
            do {
                guard try await server.isReady() else { return .failed(service.notReady) }
                let version = try await server.connect()
                let albums = try await server.allAlbums()
                return .connected(version: version, albums: albums.count)
            } catch {
                return .failed(service.describe(error))
            }
        }
    }

    /// The date of each album that needs one (new or changed), six at a time; kept on disk as
    /// they come (every 25), so that an interrupted reading is not lost.
    private func readAlbumDates(server: any PhotoServer, root: URL) async {
        let needed = catalogue.albumsNeedingDates
        guard !needed.isEmpty else { return }
        datesRead = (0, needed.count)
        defer {
            // Cut short by a new connection: the progress is that connection's, and after a change
            // of server the dates on hand are the new server's, not to be written under this one.
            if !Task.isCancelled { datesRead = nil }
            if self.root == root { saveDates(for: root) }
        }
        var index = 0
        await withTaskGroup(of: (album: ServerAlbum, read: Bool, date: Date?).self) { group in
            func next() {
                guard index < needed.count else { return }
                let album = needed[index]
                index += 1
                group.addTask {
                    // A failure is not kept: the date is read again at the next connection.
                    do { return (album, true, try await server.newestPhotoDate(album: album.uid)) } catch { return (album, false, nil) }
                }
            }
            for _ in 0..<min(6, needed.count) { next() }
            var done = 0
            while let result = await group.next() {
                if Task.isCancelled { group.cancelAll(); return }
                if result.read { catalogue.setDate(result.date, for: result.album) }
                done += 1
                datesRead = (done, needed.count)
                if done % 25 == 0, self.root == root { saveDates(for: root) }
                next()
            }
        }
    }

    private func datesFile(for root: URL) -> URL {
        let name = root.absoluteString.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        return cacheFolder.appendingPathComponent("Album dates \(name).json")
    }

    private func loadDates(for root: URL) -> ServerCatalogue {
        guard let data = try? Data(contentsOf: datesFile(for: root)),
              let dates = try? JSONDecoder().decode([String: ServerCatalogue.DateEntry].self, from: data) else { return ServerCatalogue() }
        return ServerCatalogue(dates: dates)
    }

    private func saveDates(for root: URL) {
        try? FileManager.default.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(catalogue.dates) { try? data.write(to: datesFile(for: root), options: .atomic) }
    }

    // MARK: Albums and photos

    /// The albums to list in the sidebar.
    var listedAlbums: [ServerAlbum] { catalogue.listed(search: albumSearch, order: settings.albumOrder(of: service)) }

    func date(of album: ServerAlbum) -> Date? { catalogue.date(of: album) }

    func album(_ uid: String) -> ServerAlbum? { catalogue.albums.first { $0.uid == uid } }

    var photoOrder: PhotoServerOrder { settings.newestFirst(of: service) ? .newest : .oldest }

    /// The order chosen changed: the photos on hand are sorted again; a reading under way starts
    /// again in the new order, so that the first photos shown are the right ones.
    func orderChanged() {
        if isLoadingPhotos { loadPhotos() } else { regroup() }
    }

    private func regroup() {
        let shown = browse == .marked ? marked : (showMarkedOnly ? photos.filter { markedIDs.contains($0.uid) } : photos)
        groups = ServerDayGroup.grouped(shown, order: photoOrder)
    }

    /// The number of photos shown.
    var shownCount: Int { groups.reduce(0) { $0 + $1.photos.count } }

    /// Reads the photos of what is browsed (the marked ones are already here), shown page by
    /// page as they arrive. `quietly`: the photos on screen stay until the new list is read
    /// (no progress shown, an error leaves them as they are).
    func loadPhotos(quietly: Bool = false) {
        photosTask?.cancel()
        photosAreStale = false
        guard let server, let browse, browse != .marked else {
            isLoadingPhotos = false
            regroup()
            return
        }
        let album: String? = if case .album(let uid) = browse { uid } else { nil }
        if !quietly {
            isLoadingPhotos = true
            photosError = nil
        }
        let order = photoOrder
        var progress: (@Sendable ([ServerPhoto]) async -> Void)?
        if !quietly {
            progress = { @Sendable [weak self] partial in
                await self?.received(partial, for: browse)
            }
        }
        let report = progress
        photosTask = Task {
            do {
                let photos = try await server.allPhotos(album: album, order: order, received: report)
                guard !Task.isCancelled, self.browse == browse else { return }
                if photos != self.photos { self.photos = photos }
                updateMarked(from: photos)
                photosError = nil
                isLoadingPhotos = false
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, self.browse == browse else { return }
                if quietly {
                    photosAreStale = true
                    return
                }
                photosError = service.describe(error)
                isLoadingPhotos = false
            }
        }
    }

    private func received(_ partial: [ServerPhoto], for browse: Browse) {
        guard self.browse == browse, isLoadingPhotos else { return }
        photos = partial
    }

    // MARK: Marks

    /// The photos marked that were just read again: as they are now (one may have been edited).
    private func updateMarked(from photos: [ServerPhoto]) {
        guard !marked.isEmpty else { return }
        var now: [String: ServerPhoto] = [:]
        for photo in photos where markedIDs.contains(photo.uid) { now[photo.uid] = photo }
        marked = marked.map { now[$0.uid] ?? $0 }
    }

    func isMarked(_ photo: ServerPhoto) -> Bool { markedIDs.contains(photo.uid) }

    /// The marks change what is shown only with *Only marked* or in *Marked photos*.
    private func marksChanged() {
        if showMarkedOnly || browse == .marked { regroup() }
    }

    func toggleMark(_ photo: ServerPhoto) {
        if markedIDs.remove(photo.uid) != nil {
            marked.removeAll { $0.uid == photo.uid }
        } else {
            markedIDs.insert(photo.uid)
            marked.append(photo)
        }
        marksChanged()
    }

    /// Marks every photo of `photos`, or takes the mark off them all when they are all marked.
    func toggleMarks(_ photos: [ServerPhoto]) {
        if photos.allSatisfy(isMarked) {
            unmark(photos)
        } else {
            for photo in photos where markedIDs.insert(photo.uid).inserted { marked.append(photo) }
            marksChanged()
        }
    }

    /// Takes the marks off `photos` (also those added to the list).
    func unmark(_ photos: [ServerPhoto]) {
        let ids = Set(photos.map(\.uid))
        markedIDs.subtract(ids)
        marked.removeAll { ids.contains($0.uid) }
        marksChanged()
    }

    func clearMarks() {
        marked = []
        markedIDs = []
        if browse == .marked { showMarkedOnly = false }
        regroup()
    }

    // MARK: Downloading

    /// Downloads the file to print of each photo (the original, or the server's JPEG of a RAW)
    /// into the app's own folder, three at a time; the files in the order the photos were taken,
    /// how many photos had none the app can read, and how many are no longer on the server.
    func download(_ photos: [ServerPhoto]) async throws -> (files: [URL], skipped: Int, gone: Int) {
        guard let server else { throw PhotoServerError.unreachable(tr("Not connected.")) }
        let ordered = photos.sorted { ($0.takenDate ?? .distantFuture, $0.uid) < ($1.takenDate ?? .distantFuture, $1.uid) }
        var found: [Int: URL] = [:], skipped = 0, gone = 0
        downloadProgress = (0, ordered.count)
        defer { downloadProgress = nil }
        let folder = downloadFolder, service = service
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let onHand = downloaded
        var pending = Array(ordered.enumerated())[...]
        try await withThrowingTaskGroup(of: Downloaded.self) { group in
            func start() {
                guard let (index, photo) = pending.popFirst() else { return }
                let kept = onHand[photo.uid].flatMap { FileManager.default.fileExists(atPath: $0.url.path) ? $0 : nil }
                group.addTask { try await Self.fetch(photo, at: index, kept: kept, from: server, of: service, into: folder) }
            }
            for _ in 0..<3 { start() }
            while let item = try await group.next() {
                if let file = item.file {
                    // Another file than the one on hand: its texts are written.
                    let isNew = downloaded[item.photo.uid]?.url != file.url
                    keep(file, of: item.photo.uid)
                    if isNew { prefillTexts(of: item, in: file.url) }
                    found[item.index] = file.url
                } else if item.isGone {
                    gone += 1
                } else {
                    skipped += 1
                }
                downloadProgress = (found.count + skipped + gone, ordered.count)
                start()
            }
        }
        // A proxy in front of a stopped server may answer "not found" to everything: the photos
        // are gone only if the server is there.
        if gone > 0, try await !server.isReady() { throw PhotoServerError.invalidResponse }
        return (found.keys.sorted().compactMap { found[$0] }, skipped, gone)
    }

    private struct Downloaded: Sendable {
        var index: Int
        var photo: ServerPhoto
        /// nil: no file the app can read, or no longer on the server (`isGone`).
        var file: Kept?
        var isGone = false
        var caption: String?
        var date: Date?
    }

    /// The file to print of a photo as it is on the server now: the one on hand (`kept`) when it is
    /// still that, else downloaded into `folder`.
    nonisolated private static func fetch(_ listed: ServerPhoto, at index: Int, kept: Kept?, from server: any PhotoServer,
                                          of service: PhotoService, into folder: URL) async throws -> Downloaded {
        do {
            return try await read(listed, at: index, kept: kept, from: server, of: service, into: folder)
        } catch PhotoServerError.gone {
            // One photo deleted on the server does not stop the others; a copy on hand is still good.
            return Downloaded(index: index, photo: listed, file: kept, isGone: kept == nil)
        }
    }

    nonisolated private static func read(_ listed: ServerPhoto, at index: Int, kept: Kept?, from server: any PhotoServer,
                                          of service: PhotoService, into folder: URL) async throws -> Downloaded {
        try Task.checkCancellation()
        // A file of an earlier session: PhotoPrism's is taken as it is; Immich's may have been
        // edited since, and is downloaded again (the same content gives the same file).
        if let kept, kept.version == nil, service == .photoPrism { return Downloaded(index: index, photo: listed, file: kept) }
        let photo = try await server.current(listed)
        guard let file = photo.printFile(readable: readable) else { return Downloaded(index: index, photo: photo) }
        let version = Self.version(file, of: photo)
        if let kept, kept.version == version { return Downloaded(index: index, photo: photo, file: kept) }
        let (location, name) = try await server.download(file, of: photo)
        defer { try? FileManager.default.removeItem(at: location) }
        let copy = try PhotoImport.copy(location, named: name, into: folder)
        let caption = await server.personalCaption(of: photo)
        // A date that may be only the file's counts when the photo has one of its own.
        let unconfirmed = photo.unconfirmedTakenDate.flatMap { PhotoMetadata.dateTaken(copy) == nil ? nil : $0 }
        return Downloaded(index: index, photo: photo, file: Kept(url: copy, version: version), caption: caption,
                          date: photo.knownTakenDate ?? unconfirmed)
    }

    /// Writes what the server knows of a photo into the captions of the file downloaded: the title
    /// or caption a person wrote, the town (else region, else country) for the postmark, and the
    /// date when the server knows it.
    private func prefillTexts(of item: Downloaded, in file: URL) {
        let photo = item.photo, locale = Localizer.shared.language.locale
        let country = photo.placeCountryCode.flatMap { locale.localizedString(forRegionCode: $0.uppercased()) }
            ?? (photo.placeCountryName.isEmpty ? nil : photo.placeCountryName)
        captions.prefill(file, caption: item.caption, place: photo.postmarkPlace ?? country, date: item.date.map(Self.wallClock))
    }

    /// The server's local time (read as UTC so that it is never shifted) as the same clock time
    /// here, as the app reads the dates of the files.
    static func wallClock(_ date: Date) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return Calendar(identifier: .gregorian).date(from: parts) ?? date
    }
}

/// The thumbnails of the servers' photos and album covers: in memory, and on disk in the app's
/// caches (at most `limit` bytes; the least recently used go first).
final class PhotoServerThumbnails: @unchecked Sendable {
    let folder: URL
    let limit: Int
    private let memory = NSCache<NSString, CGImage>()
    private let gate = Gate(width: 6)

    init(folder: URL, limit: Int = 300 * 1024 * 1024) {
        self.folder = folder
        self.limit = limit
        // Decoded pictures: at most about 256 MB (a fit_720 is about 1.5 MB, a fit_1920 about 10 MB).
        memory.totalCostLimit = 256 * 1024 * 1024
    }

    private func keep(_ image: CGImage, _ key: String) {
        memory.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
    }

    static func key(_ hash: String, _ size: ThumbnailSize) -> String { "\(hash)_\(size.rawValue)" }

    func cached(_ key: String) -> CGImage? { memory.object(forKey: key as NSString) }

    /// The thumbnail kept as `key` (hash and size): from memory, from disk, or from the server.
    /// Off the main thread: reading and decoding the files.
    @concurrent
    func image(_ hash: String, size: ThumbnailSize, server: any PhotoServer) async -> CGImage? {
        let key = Self.key(hash, size)
        if let image = memory.object(forKey: key as NSString) { return image }
        let file = folder.appendingPathComponent(key + ".jpg")
        if let data = try? Data(contentsOf: file), let image = Self.decode(data) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            keep(image, key)
            return image
        }
        await gate.enter()
        defer { Task { await gate.leave() } }
        guard !Task.isCancelled, let data = try? await server.thumbnail(hash, size: size), let image = Self.decode(data) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        keep(image, key)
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
