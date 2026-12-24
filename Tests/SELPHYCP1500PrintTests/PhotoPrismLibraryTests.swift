import XCTest
@testable import SELPHYCP1500Print
import PhotoServerClient

@MainActor
final class PhotoPrismLibraryTests: XCTestCase {
    private func makeLibrary(password: String? = FakePhotoPrism.password, address: String = FakePhotoPrism.address,
                             captions: PhotoCaptions = PhotoCaptions()) throws -> (PhotoServerLibrary, AppSettings, URL) {
        FakePhotoPrism.reset()
        let suite = "selphy-photoprism-\(UUID().uuidString)"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        settings.usePhotoPrism = true
        settings.photoPrismAddress = address
        let library = PhotoServerLibrary(service: .photoPrism, settings: settings, secrets: MemorySecrets(password), session: FakePhotoPrism.session(),
                                        cacheFolder: folder, captions: captions)
        return (library, settings, folder)
    }

    private func wait(_ condition: @MainActor () -> Bool, timeout: TimeInterval = 5) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func testNothingHappensUntilAnAddressAndPasswordAreSet() throws {
        let (library, _, _) = try makeLibrary(password: nil)
        XCTAssertFalse(library.isConfigured)
        library.connectIfNeeded()
        XCTAssertEqual(library.connection, .notSet)
    }

    func testAServerOutsideTheLocalNetworkIsRefused() throws {
        let (library, _, _) = try makeLibrary(address: "photos.example.com")
        library.connect()
        XCTAssertEqual(library.connection, .failed(PhotoService.photoPrism.describe(PhotoServerError.notLocal)))
    }

    func testConnectingListsTheAlbumsByTheDateOfTheirNewestPhoto() async throws {
        let (library, settings, folder) = try makeLibrary()
        library.connect()
        await wait { library.datesRead == nil && library.connection != .connecting && library.date(of: library.catalogue.albums[0]) != nil }
        XCTAssertEqual(library.connection, .connected(version: "261029-fake"))
        XCTAssertEqual(library.listedAlbums.map(\.title), ["250704 - iPhone", "250601 - Viaggio", "Vuoto"], "newest first, the empty album last")
        settings.photoPrismAlbumOrder = .name
        XCTAssertEqual(library.listedAlbums.map(\.title), ["250601 - Viaggio", "250704 - iPhone", "Vuoto"])
        library.albumSearch = "iphone"
        XCTAssertEqual(library.listedAlbums.map(\.title), ["250704 - iPhone"])
        XCTAssertEqual(library.browse, .all, "every photo is shown first")
        // The dates are kept: a new connection does not read them again.
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("Album dates") }
        XCTAssertEqual(saved.count, 1)
        let again = PhotoServerLibrary(service: .photoPrism, settings: settings, secrets: MemorySecrets(FakePhotoPrism.password), session: FakePhotoPrism.session(),
                                      cacheFolder: folder)
        again.connect()
        await wait { again.connection != .connecting }
        XCTAssertNil(again.datesRead)
        XCTAssertNotNil(again.date(of: again.catalogue.albums[0]))
    }

    func testAWrongPasswordIsTold() async throws {
        let (library, _, _) = try makeLibrary(password: "wrong")
        library.connect()
        await wait { library.connection != .connecting }
        XCTAssertEqual(library.connection, .failed(PhotoService.photoPrism.describe(PhotoServerError.unauthorized)))
        let result = await PhotoServerLibrary.test(.photoPrism, address: FakePhotoPrism.address, password: "wrong", session: FakePhotoPrism.session())
        XCTAssertEqual(result, .failed(PhotoService.photoPrism.describe(PhotoServerError.unauthorized)))
        let good = await PhotoServerLibrary.test(.photoPrism, address: "192.168.1.110:2342", password: FakePhotoPrism.password, session: FakePhotoPrism.session())
        XCTAssertEqual(good, .connected(version: "261029-fake", albums: 3))
    }

    func testPhotosOfAnAlbumByDayWithoutVideosAndMarkedForPrinting() async throws {
        let (library, settings, _) = try makeLibrary()
        library.connect()
        await wait { library.connection != .connecting && !library.isLoadingPhotos }
        library.browse = .album("a-iphone")
        await wait { !library.isLoadingPhotos }
        XCTAssertEqual(library.photos.map(\.uid), ["p-heic"], "the video has nothing to print")
        library.browse = .all
        await wait { !library.isLoadingPhotos }
        XCTAssertEqual(library.groups.flatMap(\.photos).map(\.uid), ["p-heic", "p-raw", "p-jpeg"], "newest first by default")
        settings.photoPrismNewestFirst = false
        library.orderChanged()
        XCTAssertEqual(library.groups.flatMap(\.photos).map(\.uid), ["p-jpeg", "p-raw", "p-heic"], "sorted again without reading again")
        XCTAssertEqual(library.groups.count, 3, "one group a day")
        XCTAssertEqual(library.shownCount, 3)

        let jpeg = library.photos.first { $0.uid == "p-jpeg" }!, heic = library.photos.first { $0.uid == "p-heic" }!
        library.toggleMark(heic)
        library.toggleMark(jpeg)
        XCTAssertEqual(library.marked.map(\.uid), ["p-heic", "p-jpeg"])
        library.showMarkedOnly = true
        XCTAssertEqual(Set(library.groups.flatMap(\.photos).map(\.uid)), ["p-heic", "p-jpeg"], "only the marked ones")
        library.toggleMark(jpeg)
        XCTAssertEqual(library.groups.flatMap(\.photos).map(\.uid), ["p-heic"])
        // The marks stay while browsing other albums; the "Marked photos" entry gathers them.
        library.browse = .album("a-trip")
        await wait { !library.isLoadingPhotos }
        XCTAssertFalse(library.showMarkedOnly, "a new album shows all its photos")
        XCTAssertEqual(library.marked.map(\.uid), ["p-heic"])
        library.toggleMarks(library.photos)
        XCTAssertEqual(Set(library.marked.map(\.uid)), ["p-heic", "p-jpeg", "p-raw"])
        library.toggleMarks(library.photos)
        XCTAssertEqual(library.marked.map(\.uid), ["p-heic"], "a day all marked: the button takes the marks off")
        library.browse = .marked
        XCTAssertEqual(library.groups.flatMap(\.photos).map(\.uid), ["p-heic"])
        library.clearMarks()
        XCTAssertTrue(library.marked.isEmpty)
        XCTAssertTrue(library.groups.isEmpty)
        // Another server: the albums, photos and marks of this one are forgotten.
        library.toggleMark(heic)
        settings.photoPrismAddress = "http://192.168.1.111:2342"
        library.connect()
        XCTAssertTrue(library.marked.isEmpty)
        XCTAssertTrue(library.catalogue.albums.isEmpty)
        XCTAssertNil(library.browse)
    }

    func testPhotosAddedInPhotoPrismAppearWithoutReconnecting() async throws {
        let (library, _, _) = try makeLibrary()
        library.connect()
        await wait { library.connection != .connecting && library.datesRead == nil && !library.isLoadingPhotos }
        library.browse = .album("a-trip")
        await wait { !library.isLoadingPhotos }
        XCTAssertEqual(library.photos.map(\.uid), ["p-raw", "p-jpeg"])
        let raw = library.photos[0]
        library.toggleMark(raw)
        // Nothing changed: nothing is read again.
        library.checkForChanges()
        await wait { !library.isChecking }
        XCTAssertEqual(library.photos.map(\.uid), ["p-raw", "p-jpeg"])

        // A photo uploaded to the album in PhotoPrism: the album's count and date change.
        FakePhotoPrism.change {
            FakePhotoPrism.photos["p-new"] = ["UID": "p-new", "TakenAtLocal": "2025-08-15T18:00:00Z", "CreatedAt": "2026-12-19T08:00:00Z",
                                              "Width": 1600, "Height": 1200, "Hash": "h-new", "FileName": "2025/new.jpg", "Type": "image",
                                              "Files": [["Name": "2025/new.jpg", "Root": "/", "Hash": "h-new", "MediaType": "image",
                                                         "Primary": true, "Width": 1600, "Height": 1200]]]
            FakePhotoPrism.members["a-trip"]?.append("p-new")
            FakePhotoPrism.albums[0]["PhotoCount"] = 3
            FakePhotoPrism.albums[0]["UpdatedAt"] = "2026-12-19T08:00:00Z"
        }
        library.checkForChanges()
        await wait { library.photos.count == 3 && !library.isChecking }
        XCTAssertEqual(library.photos.map(\.uid), ["p-new", "p-raw", "p-jpeg"], "read again, quietly")
        XCTAssertFalse(library.isLoadingPhotos)
        XCTAssertTrue(library.isMarked(raw), "the marks stay")
        let trip = try XCTUnwrap(library.album("a-trip"))
        XCTAssertEqual(trip.photoCount, 3)
        XCTAssertEqual(library.date(of: trip), ServerDates.parse("2025-08-15T18:00:00Z"), "the album's date read again")

        // A photo added to the library only: All photos shows it at the next look.
        library.browse = .all
        await wait { !library.isLoadingPhotos }
        XCTAssertEqual(library.photos.count, 4)
        FakePhotoPrism.change {
            FakePhotoPrism.photos["p-late"] = ["UID": "p-late", "TakenAtLocal": "2025-09-01T10:00:00Z", "CreatedAt": "2026-12-19T09:00:00Z",
                                               "Hash": "h-late", "FileName": "late.jpg", "Type": "image",
                                               "Files": [["Name": "late.jpg", "Root": "/", "Hash": "h-late", "MediaType": "image", "Primary": true]]]
        }
        library.checkForChanges()
        await wait { library.photos.count == 5 && !library.isChecking }
        XCTAssertEqual(library.photos.first?.uid, "p-late")

        // An album removed in PhotoPrism leaves the sidebar; browsing it goes back to All photos.
        library.browse = .album("a-iphone")
        await wait { !library.isLoadingPhotos }
        FakePhotoPrism.change { FakePhotoPrism.albums.removeAll { $0["UID"] as? String == "a-iphone" } }
        library.checkForChanges()
        await wait { library.browse == .all && !library.isLoadingPhotos && !library.isChecking }
        XCTAssertNil(library.album("a-iphone"))
        XCTAssertEqual(library.browse, .all)
        XCTAssertEqual(library.photos.count, 5)
    }

    /// A quiet reading that fails is done again at the next look, although nothing else changed since.
    func testAQuietReadingThatFailedIsTriedAgain() async throws {
        let (library, _, _) = try makeLibrary()
        library.connect()
        await wait { library.connection != .connecting && library.datesRead == nil && !library.isLoadingPhotos }
        library.browse = .album("a-trip")
        await wait { !library.isLoadingPhotos }
        XCTAssertEqual(library.photos.count, 2)
        FakePhotoPrism.change {
            FakePhotoPrism.members["a-trip"]?.append("p-heic")
            FakePhotoPrism.albums[0]["PhotoCount"] = 3
            FakePhotoPrism.albums[0]["UpdatedAt"] = "2026-12-19T08:00:00Z"
            FakePhotoPrism.photosFail = true
        }
        library.checkForChanges()
        await wait { !library.isChecking && library.photosAreStale }
        XCTAssertEqual(library.photos.count, 2, "what is on screen stays")
        XCTAssertNil(library.photosError)
        FakePhotoPrism.change { FakePhotoPrism.photosFail = false }
        library.checkForChanges()
        await wait { !library.isChecking && library.photos.count == 3 }
        XCTAssertEqual(library.photos.count, 3)
        XCTAssertFalse(library.photosAreStale)
    }

    func testWhatPhotoPrismKnowsFillsTheCaptionsPlacesAndDates() async throws {
        let captions = PhotoCaptions()
        let (library, _, _) = try makeLibrary(captions: captions)
        library.connect()
        await wait { library.connection != .connecting && !library.isLoadingPhotos }
        let result = try await library.download(library.photos)
        XCTAssertEqual(result.files.count, 3)
        let jpeg = result.files[0], raw = result.files[1], heic = result.files[2]
        XCTAssertEqual(captions.caption(for: jpeg), "Tramonto al mare", "a title typed in PhotoPrism")
        XCTAssertEqual(captions.caption(for: raw), "Con i nonni", "a caption typed in PhotoPrism, its first line")
        XCTAssertEqual(captions.caption(for: heic), "", "a title PhotoPrism made, a camera's description: no caption")
        XCTAssertEqual(captions.place(for: jpeg), "Roma", "the town")
        XCTAssertEqual(captions.place(for: heic), Localizer.shared.language.locale.localizedString(forRegionCode: "FR"),
                       "no town: the country, in the app's language")
        XCTAssertEqual(captions.place(for: raw), "", "PhotoPrism does not know where")
        // PhotoPrism's date, as the same clock time here (the files' dates are read that way too).
        let date = try XCTUnwrap(captions.knownDate(for: heic) ?? nil)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute], [2025, 7, 4, 12, 0])
        XCTAssertNil(captions.knownDate(for: raw), "PhotoPrism does not say where its date comes from: the file's own is read")
        // The photo each file came from, for the print history.
        XCTAssertEqual(library.photoUID(of: jpeg), "p-jpeg")
        XCTAssertEqual(library.photoUID(of: heic), "p-heic")
        XCTAssertNil(library.photoUID(of: URL(fileURLWithPath: "/tmp/other.jpg")))
        // What was typed in the app is never replaced.
        let typed = URL(fileURLWithPath: "/tmp/typed.jpg")
        captions.setCaption("Mine", for: typed)
        captions.prefill(typed, caption: "PhotoPrism's", place: "Milano", date: nil)
        XCTAssertEqual(captions.caption(for: typed), "Mine")
        XCTAssertEqual(captions.place(for: typed), "Milano")
    }

    func testTheOriginalsAreDownloadedOnceAndARawPrintsItsJPEG() async throws {
        let (library, _, _) = try makeLibrary()
        library.connect()
        await wait { library.connection != .connecting && !library.isLoadingPhotos }
        let photos = library.photos
        XCTAssertEqual(photos.count, 3)
        let result = try await library.download(photos)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(result.files.map(\.lastPathComponent), ["img00.jpg", "IMG_1.CR2.jpg", "iphone.heic"], "in the order they were taken")
        XCTAssertEqual(Set(FakePhotoPrism.downloads), ["h-jpeg", "h-raw-jpg", "h-heic"], "the HEIC original, the JPEG of the RAW (three at a time)")
        XCTAssertTrue(result.files.allSatisfy { $0.path.hasPrefix(library.downloadFolder.path) })
        XCTAssertTrue(result.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        // Again: nothing downloaded twice. A new download token (the server restarted) is read once.
        FakePhotoPrism.lock.withLock { FakePhotoPrism.downloadToken = "new" }
        let again = try await library.download(photos)
        XCTAssertEqual(again.files, result.files)
        XCTAssertEqual(FakePhotoPrism.downloads.count, 3)
        // A file of an earlier session, back in the list, is taken as it is.
        library.adopt(result.files[0], uid: "p-jpeg")
        let adopted = try await library.download(photos)
        XCTAssertEqual(adopted.files, result.files)
        XCTAssertEqual(FakePhotoPrism.downloads.count, 3)
        library.clearDownloads()
        let fresh = try await library.download(photos)
        XCTAssertEqual(FakePhotoPrism.downloads.count, 6, "downloaded again with the new token, read once")
        XCTAssertEqual(fresh.files.map(\.lastPathComponent), ["img00.jpg", "IMG_1.CR2.jpg", "iphone.heic"])
        library.unmark(photos)
    }

    /// A photo marked and then deleted on the server is left out; the others are downloaded.
    func testAPhotoDeletedOnTheServerDoesNotStopTheOthers() async throws {
        let (library, _, _) = try makeLibrary()
        library.connect()
        await wait { library.connection != .connecting && !library.isLoadingPhotos }
        let photos = library.photos
        FakePhotoPrism.lock.withLock { FakePhotoPrism.deleted = ["h-heic"] }
        let result = try await library.download(photos)
        XCTAssertEqual(result.files.map(\.lastPathComponent), ["img00.jpg", "IMG_1.CR2.jpg"])
        XCTAssertEqual([result.skipped, result.gone], [0, 1])
        // Downloaded before it was deleted: the copy on hand is used.
        FakePhotoPrism.lock.withLock { FakePhotoPrism.deleted = ["h-jpeg", "h-heic"] }
        let again = try await library.download(photos)
        XCTAssertEqual(again.files, result.files)
        XCTAssertEqual(again.gone, 1)
    }

    func testThumbnailsAreKeptOnDiskAndTrimmed() async throws {
        let (library, _, folder) = try makeLibrary()
        library.connect()
        await wait { library.connection != .connecting }
        let server = try XCTUnwrap(library.server)
        let image = await library.thumbnails.image("h-jpeg", size: .cover, server: server)
        XCTAssertEqual(image?.width, 40)
        let file = folder.appendingPathComponent("Thumbnails/h-jpeg_cover.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let small = PhotoServerThumbnails(folder: folder.appendingPathComponent("Thumbnails"), limit: 0)
        small.trim()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "over the limit: the least recently used go")
    }

    func testThePasswordIsReadFromTheKeychainOnce() throws {
        let secrets = CountingSecrets("pw")
        let (library, _, _) = try makeLibrary()
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: "selphy-pp-\(UUID().uuidString)")))
        settings.usePhotoPrism = true
        let counted = PhotoServerLibrary(service: .photoPrism, settings: settings, secrets: secrets, session: FakePhotoPrism.session(), cacheFolder: library.cacheFolder)
        XCTAssertTrue(counted.hasAppPassword)
        XCTAssertTrue(counted.hasAppPassword)
        XCTAssertEqual(counted.appPassword, "pw")
        XCTAssertEqual(secrets.reads, 1)
        try counted.setAppPassword(nil)
        XCTAssertFalse(counted.hasAppPassword)
        XCTAssertEqual(secrets.reads, 1)
    }

    // MARK: The switch (1.4)

    func testPhotoPrismIsOffUntilTurnedOnAndStaysOnForThoseWhoUsedIt() throws {
        let suite = "selphy-photoprism-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let fresh = AppSettings(defaults: defaults)
        XCTAssertFalse(fresh.usePhotoPrism, "off by default")
        // As a version without the switch left it: a server connected.
        fresh.photoPrismAddress = FakePhotoPrism.address
        XCTAssertTrue(AppSettings(defaults: defaults).usePhotoPrism)
        // The server forgotten later: the choice made for them stays.
        fresh.photoPrismAddress = ""
        let later = AppSettings(defaults: defaults)
        XCTAssertTrue(later.usePhotoPrism)
        later.usePhotoPrism = false
        later.photoPrismAddress = FakePhotoPrism.address
        XCTAssertFalse(AppSettings(defaults: defaults).usePhotoPrism, "turned off by hand: not turned on again")
    }

    func testTurnedOffItAsksNothingToTheServerNorToTheKeychain() async throws {
        let (made, settings, folder) = try makeLibrary()
        settings.usePhotoPrism = false
        let secrets = CountingSecrets(FakePhotoPrism.password)
        let library = PhotoServerLibrary(service: .photoPrism, settings: settings, secrets: secrets, session: FakePhotoPrism.session(), cacheFolder: folder)
        XCTAssertFalse(library.isConfigured)
        library.connectIfNeeded()
        library.connect()
        library.checkForChanges()
        XCTAssertFalse(library.hasAppPassword)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(library.connection, .notSet)
        XCTAssertEqual(secrets.reads, 0)
        XCTAssertEqual(FakePhotoPrism.requests, 0)
        _ = made
    }

    func testTurningItOffForgetsTheAlbumsAndKeepsWhatWasSet() async throws {
        let (library, settings, _) = try makeLibrary()
        library.connect()
        await wait { library.datesRead == nil && library.connection != .connecting && !library.isLoadingPhotos }
        library.toggleMark(try XCTUnwrap(library.photos.first))
        try FileManager.default.createDirectory(at: library.downloadFolder, withIntermediateDirectories: true)
        let original = library.downloadFolder.appendingPathComponent("photo.jpg")
        try FakePhotoPrism.jpeg.write(to: original)
        settings.usePhotoPrism = false
        library.turnOff()
        XCTAssertEqual(library.connection, .notSet)
        XCTAssertTrue(library.catalogue.albums.isEmpty && library.photos.isEmpty && library.marked.isEmpty)
        let requests = FakePhotoPrism.requests
        library.checkForChanges()
        library.connectIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(FakePhotoPrism.requests, requests, "no request after turning it off")
        XCTAssertEqual(settings.photoPrismAddress, FakePhotoPrism.address)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "a photo of the list may be one of them")
        // On again: the address and the password are still there.
        settings.usePhotoPrism = true
        library.connectIfNeeded()
        await wait { library.connection != .connecting && !library.catalogue.albums.isEmpty }
        XCTAssertEqual(library.connection, .connected(version: "261029-fake"))
    }

    func testSecretsInMemory() throws {
        let secrets = MemorySecrets()
        XCTAssertNil(secrets.appPassword())
        try secrets.setAppPassword("x")
        XCTAssertEqual(secrets.appPassword(), "x")
        try secrets.setAppPassword("")
        XCTAssertNil(secrets.appPassword())
    }
}

final class CountingSecrets: PhotoServerSecrets, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    private(set) var reads = 0

    init(_ password: String?) { stored = password }

    func appPassword() -> String? { lock.withLock { reads += 1; return stored } }
    func setAppPassword(_ password: String?) throws { lock.withLock { stored = password } }
}
