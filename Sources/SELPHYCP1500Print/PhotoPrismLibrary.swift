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
    private let secrets: PhotoPrismSecrets
    /// Where the caption, place and date of the photos added are written.
    private let captions: PhotoCaptions
    private let session: URLSession
    /// Where the album dates and thumbnails are kept, and the originals downloaded.
    let cacheFolder: URL

    private(set) var connection: Connection = .notSet
    private(set) var client: PhotoPrismClient?
    private(set) var config: PhotoPrismConfig?
    private(set) var catalogue = PhotoPrismCatalogue()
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
    private(set) var photos: [PhotoPrismPhoto] = [] { didSet { regroup() } }
    private(set) var isLoadingPhotos = false
    private(set) var photosError: String?
    /// In the photo grid: only the photos marked among those of the album.
    var showMarkedOnly = false { didSet { if showMarkedOnly != oldValue { regroup() } } }
    /// The photos shown, by day: worked out when they change, not at every drawing (thousands
    /// of photos in *All photos*).
    private(set) var groups: [PhotoPrismDayGroup] = []

    /// The photos marked, in the order they were marked.
    private(set) var marked: [PhotoPrismPhoto] = []
    private var markedIDs: Set<String> = []

    /// Downloading the originals: done and total.
    private(set) var downloadProgress: (done: Int, total: Int)?
    /// The download under way (*Add to print*): kept here, not in the view, so that *Stop* still
    /// works after the sidebar was switched to the list and back.
    @ObservationIgnored var downloadTask: Task<Void, Never>?
    /// The originals downloaded in this session, by photo (the same photo is not downloaded twice).
    private var downloaded: [String: URL] = [:]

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
    private var libraryMark: PhotoPrismLibraryMark?
    /// How often the app looks for changes while PhotoPrism is shown and the app is in front.
    static let checkInterval: Duration = .seconds(120)
    let thumbnails: PhotoPrismThumbnails

    /// One session for every request to PhotoPrism: no shared cache (the app keeps the thumbnails).
    nonisolated static let session = PhotoPrismClient.makeSession()

    init(settings: AppSettings, secrets: PhotoPrismSecrets = KeychainSecrets.shared, session: URLSession = PhotoPrismLibrary.session,
         cacheFolder: URL = PhotoPrismLibrary.defaultCacheFolder, captions: PhotoCaptions = .shared) {
        self.settings = settings
        self.secrets = secrets
        self.captions = captions
        self.session = session
        self.cacheFolder = cacheFolder
        thumbnails = PhotoPrismThumbnails(folder: cacheFolder.appendingPathComponent("Thumbnails", isDirectory: true))
    }

    nonisolated static var defaultCacheFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("PhotoPrism", isDirectory: true)
    }

    /// The originals downloaded to print: emptied at every launch, like the photos received, of
    /// those no longer in the list.
    var downloadFolder: URL { cacheFolder.appendingPathComponent("Originals", isDirectory: true) }

    /// Empties the folder, except for the files named in `kept` (still in the list reopened).
    func clearDownloads(keeping kept: Set<String> = []) {
        PhotoImport.empty(downloadFolder, keeping: kept)
        downloaded = [:]
    }

    /// A file downloaded in an earlier session, back in the list: which photo it is.
    func adopt(_ file: URL, uid: String) { downloaded[uid] = file }

    /// The PhotoPrism photo a downloaded file belongs to (its UID), for the print history.
    func photoUID(of file: URL) -> String? {
        let path = file.standardizedFileURL.path
        return downloaded.first { $0.value.standardizedFileURL.path == path }?.key
    }

    /// The formats the app reads: a RAW original is printed from PhotoPrism's JPEG.
    nonisolated static let readable = PhotoImport.fileExtensions

    // MARK: The app password

    /// The app password kept in the Keychain, if any (never read while PhotoPrism is turned off).
    var appPassword: String? {
        guard settings.usePhotoPrism else { return nil }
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
    var isConfigured: Bool { !settings.photoPrismAddress.isEmpty && hasAppPassword }

    /// Connects (or connects again after a change in Settings): reads the tokens and the albums,
    /// then the dates of the albums that need them, in the background. Another server forgets the
    /// albums, photos and marks of the one before.
    func connect() {
        connectTask?.cancel()
        photosTask?.cancel()
        stopChecking()
        // A reading of album dates cut short leaves no progress behind (it no longer clears it).
        datesRead = nil
        client = nil
        config = nil
        guard settings.usePhotoPrism, let password = appPassword, !settings.photoPrismAddress.isEmpty else {
            forgetServer()
            connection = .notSet
            return
        }
        let root: URL
        switch PhotoPrismAddress.check(settings.photoPrismAddress) {
        case .success(let url): root = url
        case .failure(let error):
            forgetServer()
            connection = .failed(Self.describe(error))
            return
        }
        if root != self.root { forgetServer() }
        self.root = root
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
                libraryMark = try? await client.libraryMark()
                guard !Task.isCancelled else { return }
                connection = .connected(version: config.version)
                // An album gone from the server, or nothing browsed yet: All photos (setting it reads them).
                if case .album(let uid) = browse, !albums.contains(where: { $0.uid == uid }) {
                    browse = .all
                } else if browse == nil {
                    browse = .all
                } else {
                    loadPhotos()
                }
                await readAlbumDates(client: client, root: root)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                connection = .failed(Self.describe(error))
            }
        }
    }

    /// PhotoPrism turned off in Settings: every request under way stops, the albums and marks go,
    /// the password read from the Keychain is let go. The address, the password in the Keychain
    /// and the originals already downloaded stay.
    func turnOff() {
        downloadTask?.cancel()
        connectTask?.cancel()
        photosTask?.cancel()
        stopChecking()
        datesRead = nil
        client = nil
        config = nil
        password = nil
        forgetServer()
        connection = .notSet
    }

    private func forgetServer() {
        root = nil
        libraryMark = nil
        catalogue = PhotoPrismCatalogue()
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
    /// last look: three light requests (the configuration, the photo added last, the albums).
    /// Only what changed is read again: the albums' list and the dates of the albums changed,
    /// and the photos shown when their album (or, in *All photos*, the library) changed, which
    /// replace those on screen when read, keeping the marks and the place in the grid. A failure
    /// shows nothing: the next look tries again.
    func checkForChanges() {
        guard case .connected = connection, let client, let root, checkTask == nil,
              datesRead == nil, !isLoadingPhotos else { return }
        let generation = checkGeneration
        checkTask = Task {
            defer { if checkGeneration == generation { checkTask = nil } }
            guard let mark = try? await client.libraryMark(), let albums = try? await client.allAlbums(),
                  !Task.isCancelled, checkGeneration == generation, self.root == root else { return }
            if mark.config.previewToken != config?.previewToken || mark.config.downloadToken != config?.downloadToken {
                config = mark.config
            }
            var reload = false
            if albums != catalogue.albums {
                let before = Dictionary(catalogue.albums.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
                catalogue.albums = albums
                catalogue.dropMissing()
                if case .album(let uid) = browse {
                    if let now = albums.first(where: { $0.uid == uid }) {
                        reload = before[uid].map { $0.updatedAt != now.updatedAt || $0.photoCount != now.photoCount } ?? true
                    } else {
                        browse = .all   // the album is gone: every photo (setting it reads them)
                    }
                }
            }
            if browse == .all, mark != libraryMark { reload = true }
            libraryMark = mark
            if reload, !isLoadingPhotos { loadPhotos(quietly: true) }
            await readAlbumDates(client: client, root: root)
        }
    }

    /// What a test of the address and password found.
    enum TestOutcome: Equatable {
        case connected(version: String, albums: Int)
        case failed(String)
    }

    /// Checks the address and password given in Settings: what the server answered.
    static func test(address: String, password: String, session: URLSession = PhotoPrismLibrary.session) async -> TestOutcome {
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

    /// The date of each album that needs one (new or changed), six at a time; kept on disk as
    /// they come (every 25), so that an interrupted reading is not lost.
    private func readAlbumDates(client: PhotoPrismClient, root: URL) async {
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
                if done % 25 == 0, self.root == root { saveDates(for: root) }
                next()
            }
        }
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

    /// The order chosen changed: the photos on hand are sorted again; a reading under way starts
    /// again in the new order, so that the first photos shown are the right ones.
    func orderChanged() {
        if isLoadingPhotos { loadPhotos() } else { regroup() }
    }

    private func regroup() {
        let shown = browse == .marked ? marked : (showMarkedOnly ? photos.filter { markedIDs.contains($0.uid) } : photos)
        groups = PhotoPrismDayGroup.grouped(shown, order: photoOrder)
    }

    /// The number of photos shown.
    var shownCount: Int { groups.reduce(0) { $0 + $1.photos.count } }

    /// Reads the photos of what is browsed (the marked ones are already here), shown page by
    /// page as they arrive. `quietly`: the photos on screen stay until the new list is read
    /// (no progress shown, an error leaves them as they are).
    func loadPhotos(quietly: Bool = false) {
        photosTask?.cancel()
        guard let client, let browse, browse != .marked else {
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
        var progress: (@Sendable ([PhotoPrismPhoto]) async -> Void)?
        if !quietly {
            progress = { @Sendable [weak self] partial in
                await self?.received(partial, for: browse)
            }
        }
        let report = progress
        photosTask = Task {
            do {
                let photos = try await client.allPhotos(album: album, order: order, received: report)
                guard !Task.isCancelled, self.browse == browse else { return }
                if photos != self.photos { self.photos = photos }
                photosError = nil
                isLoadingPhotos = false
            } catch is CancellationError {
            } catch {
                guard !quietly, !Task.isCancelled, self.browse == browse else { return }
                photosError = Self.describe(error)
                isLoadingPhotos = false
            }
        }
    }

    private func received(_ partial: [PhotoPrismPhoto], for browse: Browse) {
        guard self.browse == browse, isLoadingPhotos else { return }
        photos = partial
    }

    // MARK: Marks

    func isMarked(_ photo: PhotoPrismPhoto) -> Bool { markedIDs.contains(photo.uid) }

    /// The marks change what is shown only with *Only marked* or in *Marked photos*.
    private func marksChanged() {
        if showMarkedOnly || browse == .marked { regroup() }
    }

    func toggleMark(_ photo: PhotoPrismPhoto) {
        if markedIDs.remove(photo.uid) != nil {
            marked.removeAll { $0.uid == photo.uid }
        } else {
            markedIDs.insert(photo.uid)
            marked.append(photo)
        }
        marksChanged()
    }

    /// Marks every photo of `photos`, or takes the mark off them all when they are all marked.
    func toggleMarks(_ photos: [PhotoPrismPhoto]) {
        if photos.allSatisfy(isMarked) {
            unmark(photos)
        } else {
            for photo in photos where markedIDs.insert(photo.uid).inserted { marked.append(photo) }
            marksChanged()
        }
    }

    /// Takes the marks off `photos` (also those added to the list).
    func unmark(_ photos: [PhotoPrismPhoto]) {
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

    /// Downloads the file to print of each photo (the original, or PhotoPrism's JPEG of a RAW)
    /// into the app's own folder, three at a time; the files in the order the photos were taken,
    /// and how many photos had none the app can read. A download token refused (the server
    /// restarted) is read again once.
    func download(_ photos: [PhotoPrismPhoto]) async throws -> (files: [URL], skipped: Int) {
        guard let client, let config else { throw PhotoPrismError.unreachable(tr("Not connected.")) }
        let ordered = photos.sorted { ($0.takenDate ?? .distantFuture, $0.uid) < ($1.takenDate ?? .distantFuture, $1.uid) }
        var wanted: [(index: Int, photo: PhotoPrismPhoto, file: PhotoPrismFile)] = []
        var found: [Int: URL] = [:], skipped = 0
        for (index, photo) in ordered.enumerated() {
            if let done = downloaded[photo.uid], FileManager.default.fileExists(atPath: done.path) {
                found[index] = done
            } else if let file = photo.printFile(readable: Self.readable) {
                wanted.append((index, photo, file))
            } else {
                skipped += 1
            }
        }
        downloadProgress = (found.count + skipped, ordered.count)
        defer { downloadProgress = nil }
        let folder = downloadFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var token = config.downloadToken
        var refreshed = false
        var pending = wanted[...]
        while !pending.isEmpty {
            try Task.checkCancellation()
            var refused: [(index: Int, photo: PhotoPrismPhoto, file: PhotoPrismFile)] = []
            try await withThrowingTaskGroup(of: (Int, PhotoPrismPhoto, PhotoPrismFile, Result<URL, Error>, PhotoPrismPhotoDetails?).self) { group in
                func start() {
                    guard let next = pending.popFirst() else { return }
                    let url = client.downloadURL(hash: next.file.hash, downloadToken: token)
                    group.addTask {
                        do {
                            let location = try await client.download(url)
                            defer { try? FileManager.default.removeItem(at: location) }
                            let copy = try PhotoImport.copy(location, named: next.file.fileName, into: folder)
                            // Its title and caption (a page of its own); none if it cannot be read.
                            let details = try? await client.details(of: next.photo.uid)
                            return (next.index, next.photo, next.file, .success(copy), details)
                        } catch {
                            return (next.index, next.photo, next.file, .failure(error), nil)
                        }
                    }
                }
                for _ in 0..<3 { start() }
                while let item = try await group.next() {
                    let (index, photo, file, result, details) = item
                    switch result {
                    case .success(let copy):
                        downloaded[photo.uid] = copy
                        prefillTexts(of: copy, photo: photo, details: details)
                        found[index] = copy
                        downloadProgress = (found.count + skipped, ordered.count)
                    case .failure(let error as PhotoPrismError) where error == .forbidden || error == .unauthorized:
                        guard !refreshed else { throw error }
                        refused.append((index, photo, file))
                    case .failure(let error):
                        throw error
                    }
                    if refused.isEmpty { start() }
                }
            }
            if !refused.isEmpty {
                // The token is read again once; the refused files and those not started are tried with it.
                let fresh = try await client.config()
                self.config = fresh
                token = fresh.downloadToken
                refreshed = true
                pending = (refused + Array(pending))[...]
            }
        }
        return (found.keys.sorted().compactMap { found[$0] }, skipped)
    }

    /// Writes what PhotoPrism knows of a photo into the captions of the file downloaded: the
    /// title or caption a person wrote, the town (else region, else country) for the postmark,
    /// and the date when PhotoPrism knows it.
    private func prefillTexts(of file: URL, photo: PhotoPrismPhoto, details: PhotoPrismPhotoDetails?) {
        let locale = Localizer.shared.language.locale
        let place = photo.postmarkPlace ?? photo.placeCountryCode.flatMap { locale.localizedString(forRegionCode: $0.uppercased()) }
        captions.prefill(file, caption: details?.personalCaption, place: place, date: photo.knownTakenDate.map(Self.wallClock))
    }

    /// PhotoPrism's local time (read as UTC so that it is never shifted) as the same clock time
    /// here, as the app reads the dates of the files.
    static func wallClock(_ date: Date) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return Calendar(identifier: .gregorian).date(from: parts) ?? date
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
        // Decoded pictures: at most about 256 MB (a fit_720 is about 1.5 MB, a fit_1920 about 10 MB).
        memory.totalCostLimit = 256 * 1024 * 1024
    }

    private func keep(_ image: CGImage, _ key: String) {
        memory.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
    }

    func cached(_ key: String) -> CGImage? { memory.object(forKey: key as NSString) }

    /// The thumbnail at `url`, saved as `key` (hash and size): from memory, from disk, or from the server.
    /// Off the main thread: reading and decoding the files.
    @concurrent
    func image(key: String, url: URL, client: PhotoPrismClient) async -> CGImage? {
        if let image = memory.object(forKey: key as NSString) { return image }
        let file = folder.appendingPathComponent(key + ".jpg")
        if let data = try? Data(contentsOf: file), let image = Self.decode(data) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            keep(image, key)
            return image
        }
        await gate.enter()
        defer { Task { await gate.leave() } }
        guard !Task.isCancelled, let data = try? await client.data(at: url), let image = Self.decode(data) else { return nil }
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
