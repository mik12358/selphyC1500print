import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PhotoServerClient

/// Against a real Immich (the official Docker image, started by scripts/start-immich.sh): run
/// only when IMMICH_LIVE_URL and IMMICH_LIVE_KEY are set. The library is the one
/// scripts/immich-fixtures.py makes, and the key has only the permissions the app asks for.
final class ImmichLiveTests: XCTestCase {
    private var client: ImmichClient!
    private let readable: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "jxl", "heic", "heif", "avif", "webp"]

    override func setUpWithError() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["IMMICH_LIVE_URL"], let key = environment["IMMICH_LIVE_KEY"] else {
            throw XCTSkip("No Immich server given (IMMICH_LIVE_URL, IMMICH_LIVE_KEY).")
        }
        client = ImmichClient(root: try PhotoServerAddress.check(address).get(), apiKey: key)
    }

    private func photo(_ name: String) async throws -> ServerPhoto {
        let all = try await client.allPhotos(album: nil, order: .newest)
        return try XCTUnwrap(all.first { $0.fileName == name }, name)
    }

    /// The first bytes of what is printed for a photo, and the name it is given.
    private func printed(_ photo: ServerPhoto) async throws -> (start: [UInt8], name: String, size: Int) {
        let file = try XCTUnwrap(photo.printFile(readable: readable))
        let (location, name) = try await client.download(file, of: photo)
        defer { try? FileManager.default.removeItem(at: location) }
        let data = try Data(contentsOf: location)
        return (Array(data.prefix(12)), name, data.count)
    }

    func testTheKeyWithOnlyTheFourPermissionsConnects() async throws {
        let ready = try await client.isReady()
        XCTAssertTrue(ready)
        let version = try await client.connect()
        print("Immich version: \(version)")
        let mark = try await client.libraryMark()
        XCTAssertEqual(mark.content.count, 3, "three months with photos")
        let again = try await client.libraryMark()
        XCTAssertEqual(again, mark, "nothing changed")
    }

    func testAWrongKeyIsRefused() async throws {
        let wrong = ImmichClient(root: client.root, apiKey: "wrong")
        do {
            _ = try await wrong.connect()
            XCTFail("a wrong key must be refused")
        } catch let error as PhotoServerError {
            XCTAssertEqual(error, .unauthorized)
        }
    }

    func testAlbumsWithTheirDatesAndCovers() async throws {
        let catalogue = ServerCatalogue(albums: try await client.allAlbums())
        XCTAssertEqual(catalogue.listed(search: "", order: .date).map(\.title), ["250704 - iPhone", "250601 - Viaggio", "Vuoto"])
        XCTAssertTrue(catalogue.albumsNeedingDates.isEmpty, "Immich gives the dates")
        let trip = try XCTUnwrap(catalogue.albums.first { $0.title == "250601 - Viaggio" })
        XCTAssertEqual(trip.photoCount, 6)
        XCTAssertEqual(trip.newestDate, ServerDates.parse("2025-06-06T00:00:00Z"))
        for size in ThumbnailSize.allCases {
            let cover = try await client.thumbnail(trip.thumb, size: size)
            XCTAssertGreaterThan(cover.count, 100)
        }
        // The archived photo is one of the album's six, not of the library's timeline.
        let photos = try await client.allPhotos(album: trip.uid, order: .oldest)
        XCTAssertEqual(photos.map(\.fileName), (0..<6).map { "img0\($0).jpg" })
        let empty = try await client.allPhotos(album: try XCTUnwrap(catalogue.albums.first { $0.title == "Vuoto" }).uid, order: .oldest)
        XCTAssertTrue(empty.isEmpty)
    }

    func testPhotosArePagedAndOrderedByDate() async throws {
        let all = try await client.allPhotos(album: nil, order: .newest)
        XCTAssertEqual(all.count, 14, "15 uploaded, one archived")
        XCTAssertFalse(all.contains { $0.fileName == "img03.jpg" })
        XCTAssertEqual(all.first?.fileName, "iphone.heic")
        XCTAssertEqual(all.first?.takenDate, ServerDates.parse("2025-07-04T12:00:00Z"), "the camera's clock")
        var paged: [String] = [], next: Int? = 1
        while let page = next {
            let read = try await client.photos(album: nil, order: .newest, page: page, count: 5)
            paged += read.photos.map(\.uid)
            next = read.next
        }
        XCTAssertEqual(paged, all.map(\.uid))
        for name in ["img05.jpg", "img02.jpg"] {
            let thumbnail = try await client.thumbnail(try XCTUnwrap(all.first { $0.fileName == name }).hash, size: .grid)
            XCTAssertGreaterThan(thumbnail.count, 100)
        }
    }

    func testDescriptionsAndPlaces() async throws {
        let described = try await photo("img00.jpg"), camera = try await photo("img01.jpg")
        let caption = await client.personalCaption(of: described), none = await client.personalCaption(of: camera)
        XCTAssertEqual(caption, "Tramonto al mare", "the first line")
        XCTAssertNil(none, "a camera's description")
        XCTAssertEqual(described.postmarkPlace, "Rome")
        XCTAssertEqual(described.placeCountryName, "Italy")
        XCTAssertNil(camera.postmarkPlace)
    }

    func testTheOriginalIsDownloadedAsItIs() async throws {
        let jpeg = try await printed(try await photo("img05.jpg"))
        XCTAssertEqual(Array(jpeg.start.prefix(2)), [0xFF, 0xD8])
        XCTAssertEqual(jpeg.name, "img05.jpg")
        let heic = try await printed(try await photo("iphone.heic"))
        XCTAssertEqual(Array(heic.start[4..<8]), Array("ftyp".utf8), "the HEIC, not a JPEG of it")
        XCTAssertEqual(heic.name, "iphone.heic")
    }

    func testAPhotoNoLongerThereIsGone() async throws {
        let id = "00000000-0000-4000-8000-000000000000", file = ServerFile(name: "a.jpg", hash: "00000000-0000-4000-8000-000000000000")
        do {
            _ = try await client.current(ServerPhoto(uid: id))
            XCTFail("not there")
        } catch let error as PhotoServerError { XCTAssertEqual(error, .gone) }
        do {
            _ = try await client.download(file, of: ServerPhoto(uid: id))
            XCTFail("not there")
        } catch is PhotoServerError {}
    }

    func testARawPrintsImmichsJPEG() async throws {
        let raw = try await photo("raw.dng")
        let file = try XCTUnwrap(raw.printFile(readable: readable))
        XCTAssertFalse(file.isOriginal)
        let result = try await printed(raw)
        XCTAssertEqual(Array(result.start.prefix(2)), [0xFF, 0xD8])
        XCTAssertEqual(result.name, "raw.jpg")
    }

    func testAPhotoEditedInImmichPrintsAsEdited() async throws {
        let edited = try await photo("img02.jpg")
        let file = try XCTUnwrap(edited.printFile(readable: readable))
        XCTAssertTrue(file.isEdited)
        XCTAssertEqual([file.width, file.height], [1200, 800], "as cropped there")
        let result = try await printed(edited)
        XCTAssertEqual(Array(result.start.prefix(2)), [0xFF, 0xD8])
        XCTAssertEqual(result.name, "img02.jpg")
        // Asked for on its own (before a download), it is the photo of the lists.
        let now = try await client.current(edited)
        XCTAssertEqual(now, edited)
        XCTAssertFalse(now.revision.isEmpty)
        // Not the original, which is another file.
        let (location, _) = try await client.download(ServerFile(name: "img02.jpg", hash: edited.uid), of: edited)
        defer { try? FileManager.default.removeItem(at: location) }
        XCTAssertNotEqual(try Data(contentsOf: location).count, result.size)
    }
}
