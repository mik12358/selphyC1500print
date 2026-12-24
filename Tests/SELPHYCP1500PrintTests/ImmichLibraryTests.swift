import XCTest
@testable import SELPHYCP1500Print
import PhotoServerClient

/// The Immich library as the window browses it. What it shares with PhotoPrism's (marks, changes
/// on the server, turning it off) is tested in `PhotoPrismLibraryTests`.
@MainActor
final class ImmichLibraryTests: XCTestCase {
    private func makeLibrary(key: String? = FakeImmich.key, captions: PhotoCaptions = PhotoCaptions()) throws -> (PhotoServerLibrary, AppSettings) {
        FakeImmich.reset()
        let suite = "selphy-immich-\(UUID().uuidString)"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        settings.useImmich = true
        settings.immichAddress = FakeImmich.address
        return (PhotoServerLibrary(service: .immich, settings: settings, secrets: MemorySecrets(key), session: FakeImmich.session(),
                                   cacheFolder: folder, captions: captions), settings)
    }

    private func wait(_ condition: @MainActor () -> Bool, timeout: TimeInterval = 5) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func connected(_ library: PhotoServerLibrary) async {
        library.connect()
        await wait { library.connection != .connecting && !library.isLoadingPhotos }
    }

    func testOffByDefaultAndApartFromPhotoPrism() throws {
        let suite = "selphy-immich-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.useImmich)
        settings.immichAddress = FakeImmich.address
        settings.immichAlbumOrder = .name
        settings.immichNewestFirst = false
        XCTAssertFalse(AppSettings(defaults: defaults).useImmich, "an address does not turn it on")
        settings.useImmich = true
        let later = AppSettings(defaults: defaults)
        XCTAssertTrue(later.uses(.immich))
        XCTAssertEqual(later.address(of: .immich), FakeImmich.address)
        XCTAssertEqual(later.albumOrder(of: .immich), .name)
        XCTAssertFalse(later.newestFirst(of: .immich))
        XCTAssertFalse(later.uses(.photoPrism))
        XCTAssertEqual(later.address(of: .photoPrism), "")
        XCTAssertEqual(later.albumOrder(of: .photoPrism), .date)
    }

    func testTurnedOffItAsksNothingToTheServerNorToTheKeychain() async throws {
        let (made, settings) = try makeLibrary()
        settings.useImmich = false
        let secrets = CountingSecrets(FakeImmich.key)
        let library = PhotoServerLibrary(service: .immich, settings: settings, secrets: secrets, session: FakeImmich.session(), cacheFolder: made.cacheFolder)
        library.connectIfNeeded()
        library.connect()
        library.checkForChanges()
        XCTAssertFalse(library.hasAppPassword)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(library.connection, .notSet)
        XCTAssertEqual(secrets.reads, 0)
        XCTAssertEqual(FakeImmich.requests, 0)
    }

    func testAlbumsWithTheirDatesAndPhotosByDay() async throws {
        let (library, _) = try makeLibrary()
        await connected(library)
        XCTAssertEqual(library.connection, .connected(version: "4.0.1"))
        XCTAssertEqual(library.listedAlbums.map(\.title), ["250601 - Viaggio", "Vuoto"])
        XCTAssertNil(library.datesRead, "Immich gives the dates with the albums")
        XCTAssertEqual(library.date(of: library.listedAlbums[0]), ServerDates.parse("2025-06-03T00:00:00Z"))
        XCTAssertEqual(library.groups.flatMap(\.photos).map(\.uid), ["i-heic", "i-edited", "i-raw", "i-jpeg"])
        library.browse = .album("l-trip")
        await wait { !library.isLoadingPhotos && !library.photos.isEmpty }
        XCTAssertEqual(library.photos.map(\.uid), ["i-edited", "i-raw", "i-jpeg"])
        let server = try XCTUnwrap(library.server)
        let picture = await library.thumbnails.image(library.photos[0].hash, size: .grid, server: server)
        XCTAssertNotNil(picture)
    }

    func testAPhotoAddedOnTheServerAppears() async throws {
        let (library, _) = try makeLibrary()
        await connected(library)
        await wait { !library.isChecking }
        FakeImmich.lock.withLock { FakeImmich.assets.removeLast() }
        library.checkForChanges()
        await wait { library.photos.count == 3 && !library.isChecking }
        XCTAssertEqual(library.photos.map(\.uid), ["i-heic", "i-edited", "i-raw"])
    }

    func testOriginalsEditedPhotosAndRAWs() async throws {
        let captions = PhotoCaptions()
        let (library, _) = try makeLibrary(captions: captions)
        await connected(library)
        let result = try await library.download(library.photos)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(result.files.map(\.lastPathComponent), ["img00.jpg", "IMG_1.jpg", "crop.jpg", "iphone.heic"])
        XCTAssertEqual(Set(FakeImmich.downloads), ["i-jpeg original", "i-raw thumbnail?fullsize edited", "i-edited original edited", "i-heic original"])
        let jpeg = result.files[0], raw = result.files[1], edited = result.files[2], heic = result.files[3]
        XCTAssertEqual(captions.caption(for: jpeg), "Tramonto al mare", "the description's first line")
        XCTAssertEqual(captions.caption(for: raw), "", "a camera's description")
        XCTAssertEqual(captions.place(for: jpeg), "Rome")
        XCTAssertEqual(captions.place(for: heic), "France", "no town: the country")
        XCTAssertEqual(captions.place(for: edited), "")
        // A camera's photo has Immich's date; one without a camera or a date of its own may have
        // only its file's: none is written.
        let date = try XCTUnwrap(captions.knownDate(for: heic) ?? nil)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour], from: date)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour], [2025, 7, 4, 12])
        XCTAssertNil(captions.knownDate(for: jpeg))
        XCTAssertEqual(library.photoUID(of: raw), "i-raw")
    }

    /// A photo edited in Immich after the app read it, or after it was downloaded, prints as it is now.
    func testAPhotoEditedMeanwhilePrintsAsItIsNow() async throws {
        let (library, _) = try makeLibrary()
        await connected(library)
        let photo = try XCTUnwrap(library.photos.first { $0.uid == "i-jpeg" })
        let original = try await library.download([photo]).files
        let again = try await library.download([photo]).files
        XCTAssertEqual(again, original)
        XCTAssertEqual(FakeImmich.downloads, ["i-jpeg original"], "not downloaded twice")
        // `photo` was read before the edit.
        FakeImmich.edit("i-jpeg", "2026-12-23T18:00:00.000Z")
        let edited = try await library.download([photo]).files
        XCTAssertNotEqual(edited, original)
        FakeImmich.edit("i-jpeg", "2026-12-23T18:05:00.000Z")
        let editedAgain = try await library.download([photo]).files
        XCTAssertNotEqual(editedAgain, edited)
        XCTAssertEqual(FakeImmich.downloads, ["i-jpeg original", "i-jpeg original edited", "i-jpeg original edited"])
        FakeImmich.edit("i-jpeg", nil)
        let undone = try await library.download([photo]).files
        XCTAssertEqual(undone, original, "the same content is the same file")
        for file in original + edited + editedAgain { XCTAssertEqual(library.photoUID(of: file), "i-jpeg", "each is known for the print history") }
    }

    func testAPhotoDeletedOnTheServerDoesNotStopTheOthers() async throws {
        let (library, _) = try makeLibrary()
        await connected(library)
        let photos = library.photos
        FakeImmich.lock.withLock { FakeImmich.assets.removeAll { $0["id"] as? String == "i-heic" } }
        let result = try await library.download(photos)
        XCTAssertEqual(result.files.map(\.lastPathComponent), ["img00.jpg", "IMG_1.jpg", "crop.jpg"])
        XCTAssertEqual([result.skipped, result.gone], [0, 1])
        XCTAssertEqual(PhotoService.leftOut(skipped: 0, gone: 1), "1 photo is no longer on the server and was left out.")
        XCTAssertNil(PhotoService.leftOut(skipped: 0, gone: 0))
        // Nothing is given up for lost while the server is not running.
        library.clearDownloads()
        FakeImmich.lock.withLock { FakeImmich.isStopped = true }
        do {
            _ = try await library.download(photos)
            XCTFail("the server is not there")
        } catch {}
    }

    /// Immich gives the original of a photo just edited until its edited file is made: waited for.
    func testAPhotoJustEditedIsWaitedFor() async throws {
        let (library, _) = try makeLibrary()
        await connected(library)
        let photo = try XCTUnwrap(library.photos.first { $0.uid == "i-jpeg" })
        FakeImmich.edit("i-jpeg", "2026-12-23T18:00:00.000Z")
        FakeImmich.lock.withLock { FakeImmich.editsPending = 1 }
        let files = try await library.download([photo]).files
        XCTAssertGreaterThan(try Data(contentsOf: files[0]).count, FakePhotoPrism.jpeg.count, "the edited file, not the original")
        XCTAssertEqual(FakeImmich.downloads.count, 2)
    }

    /// A file of an earlier session: downloaded again (it may have been edited), its texts left alone.
    func testAFileOfAnEarlierSessionIsCheckedAgain() async throws {
        let captions = PhotoCaptions()
        let (library, _) = try makeLibrary(captions: captions)
        await connected(library)
        let photo = try XCTUnwrap(library.photos.first { $0.uid == "i-jpeg" })
        let files = try await library.download([photo]).files
        library.adopt(files[0], uid: photo.uid)
        captions.setCaption("", for: files[0])
        let same = try await library.download([photo]).files
        XCTAssertEqual(same, files)
        XCTAssertEqual(captions.caption(for: files[0]), "", "a caption removed does not come back")
        library.adopt(files[0], uid: photo.uid)
        FakeImmich.edit("i-jpeg", "2026-12-23T18:00:00.000Z")
        let edited = try await library.download([photo]).files
        XCTAssertNotEqual(edited, files)
    }

    func testAMarkedPhotoReadAgainIsShownAsItIsNow() async throws {
        let (library, _) = try makeLibrary()
        await connected(library)
        library.toggleMark(try XCTUnwrap(library.photos.first { $0.uid == "i-jpeg" }))
        FakeImmich.edit("i-jpeg", "2026-12-23T18:00:00.000Z")
        library.refresh()
        await wait { library.connection != .connecting && !library.isLoadingPhotos && library.marked.first?.files.first?.isEdited == true }
        XCTAssertEqual(library.marked.first?.files.first?.isEdited, true)
        XCTAssertEqual(library.marked.count, 1)
    }

    func testAWrongKeyAnOldServerAndAGoodOne() async throws {
        let (library, _) = try makeLibrary(key: "wrong")
        await connected(library)
        XCTAssertEqual(library.connection, .failed(PhotoService.immich.describe(PhotoServerError.unauthorized)))
        let good = await PhotoServerLibrary.test(.immich, address: "192.168.1.110:2283", password: FakeImmich.key, session: FakeImmich.session())
        XCTAssertEqual(good, .connected(version: "4.0.1", albums: 2))
        FakeImmich.lock.withLock { FakeImmich.major = 2 }
        let old = await PhotoServerLibrary.test(.immich, address: FakeImmich.address, password: FakeImmich.key, session: FakeImmich.session())
        XCTAssertEqual(old, .failed(PhotoService.immich.describe(PhotoServerError.tooOld("2.0.1"))))
        let away = await PhotoServerLibrary.test(.immich, address: "photos.example.com", password: FakeImmich.key, session: FakeImmich.session())
        XCTAssertEqual(away, .failed(PhotoService.immich.describe(PhotoServerError.notLocal)))
    }
}
