import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PhotoServerClient

/// Against a real PhotoPrism (the official Docker image, started by the CI job "photoprism" or
/// by scripts/test-photo-servers-linux.sh): run only when PHOTOPRISM_LIVE_URL and
/// PHOTOPRISM_LIVE_PASSWORD (an app password with full access) are set. The library is the one
/// scripts/photoprism-fixtures.py makes: 12 dated JPEGs, one HEIC, the albums "250601 - Viaggio"
/// (6 photos), "250704 - iPhone" (the HEIC and one JPEG) and "Vuoto" (empty).
final class PhotoPrismLiveTests: XCTestCase {
    private var client: PhotoPrismClient!

    override func setUpWithError() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["PHOTOPRISM_LIVE_URL"], let password = environment["PHOTOPRISM_LIVE_PASSWORD"] else {
            throw XCTSkip("No PhotoPrism server given (PHOTOPRISM_LIVE_URL, PHOTOPRISM_LIVE_PASSWORD).")
        }
        let root = try XCTUnwrap(PhotoServerAddress.check(address).get())
        client = PhotoPrismClient(root: root, appPassword: password)
    }

    private let readable: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "jxl", "heic", "heif", "avif", "webp"]

    func testStatusAndConfig() async throws {
        let operational = try await client.status()
        XCTAssertTrue(operational)
        let config = try await client.config()
        XCTAssertFalse(config.previewToken.isEmpty)
        XCTAssertFalse(config.downloadToken.isEmpty)
        print("PhotoPrism version: \(config.version)")
        // What the app compares every few minutes to notice photos added or removed.
        let mark = try await client.libraryMark()
        XCTAssertNotNil(mark.latestAdded)
        XCTAssertGreaterThan(mark.config.counts["photos"] ?? 0, 0)
        let again = try await client.libraryMark()
        XCTAssertEqual(again, mark, "nothing changed")
    }

    func testAWrongPasswordIsRefused() async throws {
        let wrong = PhotoPrismClient(root: client.root, appPassword: "wrong0-wrong0-wrong0-wrong0")
        do {
            _ = try await wrong.config()
            XCTFail("a wrong app password must be refused")
        } catch let error as PhotoServerError {
            XCTAssertEqual(error, .unauthorized)
        }
        do {
            _ = try await wrong.albums(offset: 0)
            XCTFail("the albums need the password")
        } catch let error as PhotoServerError {
            XCTAssertEqual(error, .unauthorized)
        }
    }

    func testAlbumsTheirDatesAndCovers() async throws {
        let config = try await client.config()
        var catalogue = ServerCatalogue(albums: try await client.allAlbums())
        XCTAssertEqual(Set(catalogue.albums.map(\.title)), ["250601 - Viaggio", "250704 - iPhone", "Vuoto"])
        for album in catalogue.albumsNeedingDates {
            catalogue.setDate(try await client.newestPhotoDate(album: album.uid), for: album)
        }
        XCTAssertEqual(catalogue.listed(search: "", order: .date).map(\.title), ["250704 - iPhone", "250601 - Viaggio", "Vuoto"])
        XCTAssertEqual(catalogue.listed(search: "viaggio", order: .date).map(\.title), ["250601 - Viaggio"])
        let trip = try XCTUnwrap(catalogue.albums.first { $0.title == "250601 - Viaggio" })
        XCTAssertEqual(trip.photoCount, 6)
        XCTAssertFalse(trip.thumb.isEmpty)
        // The cover is the thumbnail of the album's Thumb (the albums' own endpoint gives an SVG placeholder).
        let cover = try await client.data(at: client.thumbnailURL(hash: trip.thumb, size: "tile_224", previewToken: config.previewToken))
        XCTAssertEqual(Array(cover.prefix(2)), [0xFF, 0xD8], "a JPEG")
        XCTAssertTrue(catalogue.albums.first { $0.title == "Vuoto" }?.thumb.isEmpty ?? false)
    }

    func testPhotosArePagedAndOrderedByDate() async throws {
        let all = try await client.allPhotos(album: nil, order: .oldest)
        XCTAssertEqual(all.count, 13)
        // Small pages: the X-Count header leads from one to the next without losing a photo.
        var paged: [String] = [], offset: Int? = 0
        while let current = offset {
            let page = try await client.photos(album: nil, order: .oldest, offset: current, count: 5)
            paged += page.photos.map(\.uid)
            offset = page.next
        }
        XCTAssertEqual(paged, all.map(\.uid))
        let dates = all.compactMap(\.takenDate)
        XCTAssertEqual(dates.count, 13)
        XCTAssertEqual(dates, dates.sorted())
        let newest = try await client.allPhotos(album: nil, order: .newest)
        XCTAssertEqual(newest.map(\.uid), all.map(\.uid).reversed())
        XCTAssertEqual(ServerDayGroup.grouped(all, order: .oldest).count, 13, "one photo a day")
        // A title typed in PhotoPrism becomes the caption; a title PhotoPrism made itself does not.
        let titled = try XCTUnwrap(all.first { $0.title == "Tramonto al mare" }, all.map(\.title).joined(separator: ", "))
        let details = try await client.details(of: titled.uid)
        XCTAssertEqual(details.titleSource, "manual")
        XCTAssertEqual(details.personalCaption, "Tramonto al mare")
        let other = try XCTUnwrap(all.first { $0.uid != titled.uid })
        let made = try await client.details(of: other.uid)
        XCTAssertNil(made.personalCaption, "PhotoPrism's own title “\(made.title)” (\(made.titleSource))")
        XCTAssertNotNil(other.knownTakenDate, "the date read from the file (\(other.takenSource))")
        XCTAssertNil(other.postmarkPlace, "no GPS in the test photos (\(other.placeCity))")
    }

    func testTheHEICOriginalIsDownloaded() async throws {
        let config = try await client.config()
        let albums = try await client.allAlbums()
        let iphone = try XCTUnwrap(albums.first { $0.title == "250704 - iPhone" })
        let photos = try await client.allPhotos(album: iphone.uid, order: .newest)
        XCTAssertEqual(photos.count, 2)
        let heic = try XCTUnwrap(photos.first { $0.files.contains { $0.fileExtension == "heic" } })
        let file = try XCTUnwrap(heic.printFile(readable: readable))
        XCTAssertEqual(file.fileExtension, "heic", "the original, not PhotoPrism's JPEG of it")
        XCTAssertTrue(file.isOriginal)
        let location = try await client.download(client.downloadURL(hash: file.hash, downloadToken: config.downloadToken))
        defer { try? FileManager.default.removeItem(at: location) }
        let bytes = try Data(contentsOf: location)
        XCTAssertEqual(bytes.count, file.size)
        XCTAssertEqual(String(decoding: bytes[4..<8], as: UTF8.self), "ftyp", "an ISO media (HEIF) file")
        do {
            _ = try await client.download(client.downloadURL(hash: file.hash, downloadToken: "stale"))
            XCTFail("a wrong download token must be refused")
        } catch let error as PhotoServerError {
            XCTAssertTrue(error == .forbidden || error == .unauthorized, "\(error)")
        }
    }

    func testAFileNoLongerThereIsGone() async throws {
        let token = try await client.config().downloadToken
        do {
            _ = try await client.download(client.downloadURL(hash: String(repeating: "0", count: 40), downloadToken: token))
            XCTFail("not there")
        } catch let error as PhotoServerError { XCTAssertEqual(error, .gone) }
    }

    /// As the app browses it: the tokens read by themselves, and again when the server refuses them.
    func testTheServerAsTheAppBrowsesIt() async throws {
        let password = try XCTUnwrap(ProcessInfo.processInfo.environment["PHOTOPRISM_LIVE_PASSWORD"])
        let server = PhotoPrismServer(root: client.root, appPassword: password)
        let version = try await server.connect()
        XCTAssertFalse(version.isEmpty)
        let photos = try await server.allPhotos(album: nil, order: .oldest, received: nil)
        let photo = try XCTUnwrap(photos.first)
        for size in ThumbnailSize.allCases {
            let picture = try await server.thumbnail(photo.hash, size: size)
            XCTAssertEqual(Array(picture.prefix(2)), [0xFF, 0xD8])
        }
        let (location, name) = try await server.download(try XCTUnwrap(photo.printFile(readable: readable)), of: photo)
        defer { try? FileManager.default.removeItem(at: location) }
        XCTAssertEqual(name, "img00.jpg")
        let caption = await server.personalCaption(of: photo)
        XCTAssertEqual(caption, "Tramonto al mare")
        let mark = try await server.libraryMark(), again = try await server.libraryMark()
        XCTAssertEqual(mark, again)
        XCTAssertFalse(again.thumbnailsMoved)
    }
}
