import XCTest
@testable import SELPHYCP1500Print
import PhotoPrismClient

@MainActor
final class PhotoPrismLibraryTests: XCTestCase {
    private func makeLibrary(password: String? = FakePhotoPrism.password, address: String = FakePhotoPrism.address) throws -> (PhotoPrismLibrary, AppSettings, URL) {
        FakePhotoPrism.reset()
        let suite = "selphy-photoprism-\(UUID().uuidString)"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        settings.photoPrismAddress = address
        let library = PhotoPrismLibrary(settings: settings, secrets: MemorySecrets(password), session: FakePhotoPrism.session(),
                                        cacheFolder: folder)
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
        XCTAssertEqual(library.connection, .failed(PhotoPrismLibrary.describe(PhotoPrismError.notLocal)))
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
        let again = PhotoPrismLibrary(settings: settings, secrets: MemorySecrets(FakePhotoPrism.password), session: FakePhotoPrism.session(),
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
        XCTAssertEqual(library.connection, .failed(PhotoPrismLibrary.describe(PhotoPrismError.unauthorized)))
        let result = await PhotoPrismLibrary.test(address: FakePhotoPrism.address, password: "wrong", session: FakePhotoPrism.session())
        XCTAssertEqual(result, .failed(PhotoPrismLibrary.describe(PhotoPrismError.unauthorized)))
        let good = await PhotoPrismLibrary.test(address: "192.168.1.110:2342", password: FakePhotoPrism.password, session: FakePhotoPrism.session())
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
        XCTAssertEqual(library.shownGroups.flatMap(\.photos).map(\.uid), ["p-jpeg", "p-raw", "p-heic"], "oldest first by default")
        settings.photoPrismNewestFirst = true
        XCTAssertEqual(library.shownGroups.flatMap(\.photos).map(\.uid), ["p-heic", "p-raw", "p-jpeg"])
        XCTAssertEqual(library.shownGroups.count, 3, "one group a day")

        let jpeg = library.photos.first { $0.uid == "p-jpeg" }!, heic = library.photos.first { $0.uid == "p-heic" }!
        library.toggleMark(heic)
        library.toggleMark(jpeg)
        XCTAssertEqual(library.marked.map(\.uid), ["p-heic", "p-jpeg"])
        library.showMarkedOnly = true
        XCTAssertEqual(Set(library.shownGroups.flatMap(\.photos).map(\.uid)), ["p-heic", "p-jpeg"], "only the marked ones")
        library.toggleMark(jpeg)
        XCTAssertEqual(library.shownGroups.flatMap(\.photos).map(\.uid), ["p-heic"])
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
        XCTAssertEqual(library.shownGroups.flatMap(\.photos).map(\.uid), ["p-heic"])
        library.clearMarks()
        XCTAssertTrue(library.marked.isEmpty)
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
        XCTAssertEqual(FakePhotoPrism.downloads, ["h-jpeg", "h-raw-jpg", "h-heic"], "the HEIC original, the JPEG of the RAW")
        XCTAssertTrue(result.files.allSatisfy { $0.path.hasPrefix(library.downloadFolder.path) })
        XCTAssertTrue(result.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        // Again: nothing downloaded twice. A new download token (the server restarted) is read once.
        FakePhotoPrism.lock.withLock { FakePhotoPrism.downloadToken = "new" }
        let again = try await library.download(photos)
        XCTAssertEqual(again.files, result.files)
        XCTAssertEqual(FakePhotoPrism.downloads.count, 3)
        library.clearDownloads()
        let fresh = try await library.download([photos[0]])
        XCTAssertEqual(FakePhotoPrism.downloads.last, "h-jpeg", "downloaded again with the new token")
        XCTAssertEqual(fresh.files.count, 1)
        library.unmark(photos)
    }

    func testThumbnailsAreKeptOnDiskAndTrimmed() async throws {
        let (library, _, folder) = try makeLibrary()
        library.connect()
        await wait { library.connection != .connecting }
        let client = try XCTUnwrap(library.client)
        let url = client.thumbnailURL(hash: "h-jpeg", size: "tile_224", previewToken: "prev")
        let image = await library.thumbnails.image(key: "h-jpeg_tile_224", url: url, client: client)
        XCTAssertEqual(image?.width, 40)
        let file = folder.appendingPathComponent("Thumbnails/h-jpeg_tile_224.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let small = PhotoPrismThumbnails(folder: folder.appendingPathComponent("Thumbnails"), limit: 0)
        small.trim()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "over the limit: the least recently used go")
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
