import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PhotoServerClient

/// A stand-in PhotoPrism: answers each request from a handler, by path and query.
final class StubProtocol: URLProtocol {
    struct Answer {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]
    }
    nonisolated(unsafe) static var handler: ((URLRequest) -> Answer)?
    nonisolated(unsafe) static var requests: [URLRequest] = []
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let answer: Answer = Self.lock.withLock {
            Self.requests.append(request)
            return Self.handler?(request) ?? Answer(status: 404)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

actor Pages {
    var counts: [Int] = []
    func add(_ count: Int) { counts.append(count) }
}

final class PhotoPrismClientTests: XCTestCase {
    private let root = URL(string: "http://192.168.1.110:2342")!

    override func setUp() {
        super.setUp()
        StubProtocol.lock.withLock {
            StubProtocol.handler = nil
            StubProtocol.requests = []
        }
    }

    private func client(password: String = "abcdef-ghijkl-mnopqr-stuvwx") -> PhotoPrismClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return PhotoPrismClient(root: root, appPassword: password, session: URLSession(configuration: configuration))
    }

    private func json(_ object: Any, headers: [String: String] = [:]) -> StubProtocol.Answer {
        StubProtocol.Answer(status: 200, body: try! JSONSerialization.data(withJSONObject: object), headers: headers)
    }

    private func query(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Address

    func testTheAddressIsNormalised() {
        XCTAssertEqual(PhotoServerAddress.normalized("192.168.1.110:2342")?.absoluteString, "http://192.168.1.110:2342")
        XCTAssertEqual(PhotoServerAddress.normalized(" http://nas.local:2342/library/browse ")?.absoluteString, "http://nas.local:2342")
        XCTAssertEqual(PhotoServerAddress.normalized("HTTPS://photos.lan")?.absoluteString, "https://photos.lan")
        XCTAssertNil(PhotoServerAddress.normalized(""))
        XCTAssertNil(PhotoServerAddress.normalized("ftp://192.168.1.2"))
        XCTAssertNil(PhotoServerAddress.normalized("http://user:pw@192.168.1.2"), "no credentials in the address")
        XCTAssertNil(PhotoServerAddress.normalized("192.168.1.2 2342"))
    }

    func testOnlyLocalServersAreAllowed() {
        for host in ["192.168.1.110", "10.0.0.5", "172.20.1.1", "127.0.0.1", "localhost", "nas", "photoprism.local",
                     "fe80::1", "fd00::5", "169.254.3.4", "100.100.1.1", "photos.home.arpa"] {
            XCTAssertTrue(PhotoServerAddress.isLocal(host: host), host)
        }
        for host in ["8.8.8.8", "172.32.0.1", "photos.example.com", "2001:db8::1", "192.169.1.1", "1234"] {
            XCTAssertFalse(PhotoServerAddress.isLocal(host: host), host)
        }
        XCTAssertEqual(PhotoServerAddress.check("photos.example.com"), .failure(.notLocal))
        XCTAssertEqual(PhotoServerAddress.check("::::"), .failure(.badAddress))
        XCTAssertEqual(try PhotoServerAddress.check("192.168.1.110:2342").get().absoluteString, "http://192.168.1.110:2342")
    }

    // MARK: Requests

    func testTheConfigGivesTheTokensAndARefusedPasswordIsReported() async throws {
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/config")
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer good-password" {
                return self.json(["version": "261029", "previewToken": "prev", "downloadToken": "down"])
            }
            // PhotoPrism answers /config without a valid password too, without the tokens.
            return self.json(["version": "261029"])
        }
        let config = try await client(password: "good-password").config()
        XCTAssertEqual(config, PhotoPrismConfig(version: "261029", previewToken: "prev", downloadToken: "down"))
        do {
            _ = try await client(password: "wrong").config()
            XCTFail("a password without tokens must be refused")
        } catch let error as PhotoServerError {
            XCTAssertEqual(error, .unauthorized)
        }
        do {
            _ = try await client(password: "").config()
            XCTFail("no password")
        } catch let error as PhotoServerError {
            XCTAssertEqual(error, .noPassword)
        }
    }

    func testHTTPErrorsAreTold() async {
        for (status, expected) in [(401, PhotoServerError.unauthorized), (403, .forbidden), (500, .http(500))] {
            StubProtocol.handler = { _ in StubProtocol.Answer(status: status) }
            do {
                _ = try await client().albums(offset: 0)
                XCTFail("status \(status)")
            } catch let error as PhotoServerError {
                XCTAssertEqual(error, expected)
            } catch {
                XCTFail("\(error)")
            }
        }
        StubProtocol.handler = { _ in StubProtocol.Answer(status: 200, body: Data("<html>".utf8)) }
        do {
            _ = try await client().albums(offset: 0)
            XCTFail("not JSON")
        } catch let error as PhotoServerError {
            XCTAssertEqual(error, .invalidResponse)
        } catch {
            XCTFail("\(error)")
        }
    }

    func testAlbumsAreReadInBatchesWithThePassword() async throws {
        let total = PhotoPrismClient.albumBatch + 3
        StubProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abcdef-ghijkl-mnopqr-stuvwx")
            let q = self.query(request)
            XCTAssertEqual(q["type"], "album")
            let offset = Int(q["offset"]!)!, count = Int(q["count"]!)!
            let albums = (offset..<min(total, offset + count)).map { ["UID": "a\($0)", "Title": "Album \($0)", "PhotoCount": 1] as [String: Any] }
            return self.json(albums)
        }
        let albums = try await client().allAlbums()
        XCTAssertEqual(albums.count, total)
        XCTAssertEqual(albums.last?.uid, "a\(total - 1)")
        XCTAssertEqual(StubProtocol.requests.count, 2)
    }

    func testPhotoPagesFollowTheXCountHeader() async throws {
        // Merged files: 4 file rows read give 3 photos (a video and its JPEG count twice).
        StubProtocol.handler = { request in
            let q = self.query(request)
            XCTAssertEqual(q["merged"], "true")
            XCTAssertEqual(q["s"], "album1")
            XCTAssertEqual(q["order"], "oldest")
            switch q["offset"] {
            case "0":
                return self.json([["UID": "p1"], ["UID": "p2", "Type": "video"], ["UID": "p3"]], headers: ["X-Count": "4"])
            case "4":
                return self.json([["UID": "p4"]], headers: ["X-Count": "1"])
            default:
                XCTFail("unexpected offset \(q["offset"] ?? "")")
                return self.json([])
            }
        }
        let page = try await client().photos(album: "album1", order: .oldest, offset: 0, count: 4)
        XCTAssertEqual(page.photos.map(\.uid), ["p1", "p2", "p3"])
        XCTAssertEqual(page.next, 4, "the next offset counts the rows read, not the photos received")
        let last = try await client().photos(album: "album1", order: .oldest, offset: 4, count: 4)
        XCTAssertNil(last.next)
    }

    func testAllPhotosLeaveOutVideosAndRepeats() async throws {
        StubProtocol.handler = { _ in
            self.json([["UID": "p1"], ["UID": "v", "Type": "video"], ["UID": "p1"], ["UID": "l", "Type": "live"]], headers: ["X-Count": "4"])
        }
        let photos = try await client().allPhotos(album: "a", order: .newest)
        XCTAssertEqual(photos.map(\.uid), ["p1", "l"], "a live photo has a still image; a video has nothing to print")
    }

    func testTheDateOfAnAlbumIsItsNewestPhoto() async throws {
        StubProtocol.handler = { request in
            let q = self.query(request)
            XCTAssertEqual(q["count"], "1")
            XCTAssertEqual(q["order"], "newest")
            return q["s"] == "empty" ? self.json([]) : self.json([["UID": "p", "TakenAtLocal": "2025-07-04T12:30:00Z"]], headers: ["X-Count": "1"])
        }
        let date = try await client().newestPhotoDate(album: "a")
        XCTAssertEqual(date, ServerDates.parse("2025-07-04T12:30:00Z"))
        let none = try await client().newestPhotoDate(album: "empty")
        XCTAssertNil(none)
    }

    func testMediaURLsCarryTheTokens() {
        let client = client()
        XCTAssertEqual(client.thumbnailURL(hash: "abc", size: "tile_224", previewToken: "pt").absoluteString,
                       "http://192.168.1.110:2342/api/v1/t/abc/pt/tile_224")
        XCTAssertEqual(client.downloadURL(hash: "abc", downloadToken: "dt").absoluteString,
                       "http://192.168.1.110:2342/api/v1/dl/abc?t=dt")
    }

    // MARK: The file to print

    private let readable: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "jxl", "heic", "heif", "avif", "webp"]

    func testTheOriginalIsPrintedWhenTheAppCanReadIt() {
        // As PhotoPrism lists an iPhone HEIC: its JPEG (made by PhotoPrism, sidecar) is primary.
        let heic = ServerPhoto(uid: "p", files: [
            ServerFile(name: "2025/iphone.heic.jpg", root: "sidecar", hash: "jpg", fileType: "jpg", primary: true, width: 4032, height: 3024),
            ServerFile(name: "2025/iphone.heic", root: "/", hash: "heic", fileType: "heic", primary: false, width: 4032, height: 3024)
        ])
        XCTAssertEqual(heic.printFile(readable: readable)?.hash, "heic", "the original, not PhotoPrism's JPEG")
        let jpeg = ServerPhoto(uid: "j", files: [ServerFile(name: "a/b.JPG", root: "/", hash: "b", primary: true)])
        XCTAssertEqual(jpeg.printFile(readable: readable)?.hash, "b", "upper-case extensions too")
    }

    func testARawOriginalPrintsPhotoPrismsJPEG() {
        let raw = ServerPhoto(uid: "r", type: "raw", files: [
            ServerFile(name: "2025/IMG_1.CR2", root: "/", hash: "raw", fileType: "raw", mediaType: "raw", primary: false, width: 6000, height: 4000),
            ServerFile(name: "2025/IMG_1.CR2.jpg", root: "sidecar", hash: "jpg", fileType: "jpg", primary: true, width: 6000, height: 4000)
        ])
        XCTAssertEqual(raw.printFile(readable: readable)?.hash, "jpg")
        let rawAndCameraJPEG = ServerPhoto(uid: "r2", files: [
            ServerFile(name: "2025/IMG_2.NEF", root: "/", hash: "nef", mediaType: "raw"),
            ServerFile(name: "2025/IMG_2.JPG", root: "/", hash: "cam", primary: true)
        ])
        XCTAssertEqual(rawAndCameraJPEG.printFile(readable: readable)?.hash, "cam", "the camera's own JPEG beside the RAW")
        let video = ServerPhoto(uid: "v", type: "video", files: [ServerFile(name: "clip.mp4", hash: "v", mediaType: "video")])
        XCTAssertNil(video.printFile(readable: readable))
    }

    // MARK: Decoding

    func testAPhotoAsPhotoPrismSendsItDecodes() throws {
        let body = """
        [{"UID":"ptq98xioao8w0ov3","Title":"iPhone / 2025","TakenAt":"2025-07-04T10:00:00Z","TakenAtLocal":"2025-07-04T12:00:00Z",
          "Width":2000,"Height":1500,"Type":"image","Hash":"e285","FileName":"2025/iphone.heic.jpg","Private":false,"Favorite":true,
          "Caption":"","PlaceLabel":"Unknown","Description":null,"Lat":0,
          "Files":[{"UID":"f1","Name":"2025/iphone.heic","Root":"/","Hash":"5e5a","FileType":"heic","MediaType":"image","Primary":false,
                    "Width":2000,"Height":1500,"Size":2444,"OriginalName":null,"ColorProfile":null}]}]
        """
        let photos = try JSONDecoder().decode([ServerPhoto].self, from: Data(body.utf8))
        XCTAssertEqual(photos.first?.takenAtLocal, "2025-07-04T12:00:00Z", "the camera's local time, not UTC")
        XCTAssertEqual(photos.first?.favorite, true)
        XCTAssertEqual(photos.first?.files.first?.size, 2444)
        let missing = try JSONDecoder().decode(ServerPhoto.self, from: Data(#"{"UID":"x"}"#.utf8))
        XCTAssertNil(missing.takenDate)
        XCTAssertNil(ServerDates.parse("0001-01-01T00:00:00Z"), "PhotoPrism's empty date")
        XCTAssertNotNil(ServerDates.parse("2025-07-04T12:00:00.123Z"))
    }

    func testDatesAreReadAsTheSystemReadsThem() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let date = Date(timeIntervalSince1970: Double(Int.random(in: -2_000_000_000...4_000_000_000, using: &generator)))
            let text = formatter.string(from: date)
            XCTAssertEqual(ServerDates.parse(text), date, text)
        }
        XCTAssertEqual(ServerDates.parse("2024-02-29T23:59:59Z"), formatter.date(from: "2024-02-29T23:59:59Z"), "a leap day")
        XCTAssertEqual(ServerDates.parse("2025-07-04T12:00:00+02:00"), formatter.date(from: "2025-07-04T10:00:00Z"))
        XCTAssertEqual(ServerDates.parse("2025-07-04T12:00:00.5Z")?.timeIntervalSince1970,
                       formatter.date(from: "2025-07-04T12:00:00Z")!.timeIntervalSince1970 + 0.5)
        for wrong in ["", "2025-07-04", "2025-13-01T00:00:00Z", "2025-07-04T25:00:00Z", "abcd-07-04T12:00:00Z", "0001-01-01T00:00:00Z"] {
            XCTAssertNil(ServerDates.parse(wrong), wrong)
        }
    }

    func testWhatAFrameCanTakeFromPhotoPrism() throws {
        let listed = try JSONDecoder().decode([ServerPhoto].self, from: Data("""
            [{"UID": "a", "TakenAtLocal": "2025-07-04T12:00:00Z", "TakenSrc": "meta", "PlaceCity": "Roma", "PlaceState": "Lazio", "PlaceCountry": "it"},
             {"UID": "b", "TakenAtLocal": "2025-07-04T12:00:00Z", "TakenSrc": "estimate", "PlaceCity": "Unknown", "PlaceState": "Toscana", "PlaceCountry": "it"},
             {"UID": "c", "TakenAtLocal": "0001-01-01T00:00:00Z", "TakenSrc": "", "PlaceCity": "Unknown", "PlaceState": "Unknown", "PlaceCountry": "zz"}]
            """.utf8))
        XCTAssertEqual(listed.map(\.postmarkPlace), ["Roma", "Toscana", nil], "the town, else the region")
        XCTAssertEqual(listed.map(\.placeCountryCode), ["it", "it", nil])
        XCTAssertNotNil(listed[0].knownTakenDate)
        XCTAssertNil(listed[1].knownTakenDate, "a date PhotoPrism guessed is not written")
        XCTAssertNil(listed[2].knownTakenDate)

        func details(_ json: String) throws -> PhotoPrismPhotoDetails { try JSONDecoder().decode(PhotoPrismPhotoDetails.self, from: Data(json.utf8)) }
        XCTAssertEqual(try details(#"{"Title": "Al mare", "TitleSrc": "manual", "Caption": "Lungo", "CaptionSrc": "manual"}"#).personalCaption, "Al mare")
        XCTAssertEqual(try details(#"{"Title": "Beach / Rome / 2025", "TitleSrc": "", "Caption": "Con i nonni\nE altro", "CaptionSrc": "xmp"}"#).personalCaption,
                       "Con i nonni", "the caption's first line when the title is PhotoPrism's")
        XCTAssertNil(try details(#"{"Title": "Beach / 2025", "TitleSrc": "", "Caption": "SONY DSC", "CaptionSrc": "meta"}"#).personalCaption)
        XCTAssertNil(try details(#"{"Title": "  ", "TitleSrc": "manual"}"#).personalCaption)
    }

    func testTheLibraryMarkChangesWhenPhotosAreAddedOrRemoved() async throws {
        nonisolated(unsafe) var latest = "p1", photos = 10, token = "d1"
        StubProtocol.handler = { request in
            if request.url!.path.hasSuffix("/config") {
                return self.json(["version": "v", "previewToken": "p", "downloadToken": token,
                                  "count": ["photos": photos, "files": photos, "albums": 2, "people": 0]])
            }
            XCTAssertEqual(self.query(request)["order"], "added")
            XCTAssertEqual(self.query(request)["count"], "1")
            return self.json([["UID": latest]], headers: ["X-Count": "1"])
        }
        let first = try await client().libraryMark()
        XCTAssertEqual(first.latestAdded, "p1")
        XCTAssertEqual(first.config.counts["photos"], 10)
        token = "d2"
        let restarted = try await client().libraryMark()
        XCTAssertEqual(restarted, first, "new tokens alone are no change")
        XCTAssertEqual(restarted.config.downloadToken, "d2")
        latest = "p2"
        let added = try await client().libraryMark()
        XCTAssertNotEqual(added, first, "a photo added")
        photos = 9
        let removed = try await client().libraryMark()
        XCTAssertNotEqual(removed, added, "a photo removed")
    }

    #if !canImport(FoundationNetworking)   // Linux cannot download through a stand-in protocol
    /// New tokens read by a download (the server restarted) are told by the next look, once: the
    /// thumbnails that failed with the old ones are asked for again.
    func testTokensReadByADownloadMoveTheThumbnails() async throws {
        nonisolated(unsafe) var token = "1"
        StubProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/config") { return self.json(["version": "v", "previewToken": "p" + token, "downloadToken": "d" + token]) }
            if path.contains("/dl/") { return StubProtocol.Answer(status: self.query(request)["t"] == "d" + token ? 200 : 403) }
            return self.json([["UID": "p1"]], headers: ["X-Count": "1"])
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let server = PhotoPrismServer(root: root, appPassword: "pw", session: URLSession(configuration: configuration))
        _ = try await server.connect()
        let before = try await server.libraryMark()
        XCTAssertFalse(before.thumbnailsMoved)
        token = "2"
        let (location, _) = try await server.download(ServerFile(name: "a.jpg", hash: "h"), of: ServerPhoto(uid: "p1"))
        try? FileManager.default.removeItem(at: location)
        let after = try await server.libraryMark(), later = try await server.libraryMark()
        XCTAssertTrue(after.thumbnailsMoved)
        XCTAssertFalse(later.thumbnailsMoved)
    }
    #endif

    func testAllPhotosReportEachPageAsItArrives() async throws {
        StubProtocol.handler = { request in
            let offset = Int(self.query(request)["offset"]!)!
            // A full first batch (500 file rows read), then the last one.
            return offset == 0 ? self.json([["UID": "p1"], ["UID": "p2"]], headers: ["X-Count": "500"])
                               : self.json([["UID": "p3"]], headers: ["X-Count": "1"])
        }
        let pages = Pages()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let client = PhotoPrismClient(root: root, appPassword: "x", session: URLSession(configuration: configuration))
        let all = try await client.allPhotos(album: nil, order: .newest) { await pages.add($0.count) }
        XCTAssertEqual(all.map(\.uid), ["p1", "p2", "p3"])
        let counts = await pages.counts
        XCTAssertEqual(counts, [2], "told after the first page; the last one is the result")
    }

    // MARK: Catalogue

    private func album(_ uid: String, _ title: String, count: Int = 3, updated: String = "u1") -> ServerAlbum {
        ServerAlbum(uid: uid, title: title, thumb: "t", photoCount: count, updatedAt: updated)
    }

    func testAlbumsAreSearchedByEveryWordIgnoringCaseAndAccents() {
        let catalogue = ServerCatalogue(albums: [album("a", "250601 - Viaggio in Città"), album("b", "Natale 2024"), album("c", "città vecchia")])
        XCTAssertEqual(catalogue.listed(search: "citta", order: .name).map(\.uid), ["a", "c"])
        XCTAssertEqual(catalogue.listed(search: "VIAGGIO città", order: .name).map(\.uid), ["a"])
        XCTAssertEqual(catalogue.listed(search: "  ", order: .name).count, 3)
        XCTAssertEqual(catalogue.listed(search: "pasqua", order: .name), [])
    }

    func testAlbumsAreSortedByTheirNewestPhotoOrByName() {
        var catalogue = ServerCatalogue(albums: [album("a", "Album 10"), album("b", "album 9"), album("c", "Vuoto", count: 0),
                                                     album("d", "Senza data")])
        XCTAssertEqual(catalogue.listed(search: "", order: .name).map(\.uid), ["b", "a", "d", "c"], "numbers by value, case ignored")
        XCTAssertEqual(Set(catalogue.albumsNeedingDates.map(\.uid)), ["a", "b", "d"], "an empty album has no date to read")
        catalogue.setDate(ServerDates.parse("2024-12-25T10:00:00Z"), for: catalogue.albums[0])
        catalogue.setDate(ServerDates.parse("2025-06-01T10:00:00Z"), for: catalogue.albums[1])
        catalogue.setDate(nil, for: catalogue.albums[3])
        XCTAssertEqual(catalogue.albumsNeedingDates, [])
        XCTAssertEqual(catalogue.listed(search: "", order: .date).map(\.uid), ["b", "a", "d", "c"], "newest first, undated last")
    }

    func testTheDateIsReadAgainWhenTheAlbumChanges() {
        var catalogue = ServerCatalogue(albums: [album("a", "A")])
        catalogue.setDate(ServerDates.parse("2024-12-25T10:00:00Z"), for: catalogue.albums[0])
        catalogue.albums = [album("a", "A", count: 4, updated: "u2"), album("n", "New")]
        XCTAssertEqual(catalogue.albumsNeedingDates.map(\.uid), ["a", "n"])
        XCTAssertNil(catalogue.date(of: catalogue.albums[0]), "a date of an older state is not used")
        catalogue.albums = [album("n", "New")]
        catalogue.dropMissing()
        XCTAssertNil(catalogue.dates["a"])
    }

    func testPhotosAreGroupedByTheDayTheyWereTaken() {
        let photos = [ServerPhoto(uid: "late", takenAtLocal: "2025-06-02T23:30:00Z"),
                      ServerPhoto(uid: "x", takenAtLocal: ""),
                      ServerPhoto(uid: "early", takenAtLocal: "2025-06-02T00:10:00Z"),
                      ServerPhoto(uid: "first", takenAtLocal: "2025-06-01T12:00:00Z")]
        let oldest = ServerDayGroup.grouped(photos, order: .oldest)
        XCTAssertEqual(oldest.map { $0.photos.map(\.uid) }, [["first"], ["early", "late"], ["x"]],
                       "the camera's local day: 23:30 stays on its day")
        XCTAssertEqual(ServerDayGroup.grouped(photos, order: .newest).map { $0.photos.map(\.uid) }, [["late", "early"], ["first"], ["x"]])
    }
}
