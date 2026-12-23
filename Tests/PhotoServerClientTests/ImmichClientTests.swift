import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import PhotoServerClient

/// What of the Immich client needs no server (the rest: `ImmichLiveTests`).
final class ImmichClientTests: XCTestCase {
    func testTheCaptionIsTheFirstLineUnlessACameraWroteIt() {
        XCTAssertEqual(ImmichClient.caption(from: "\n  Al mare \nseconda"), "Al mare")
        XCTAssertNil(ImmichClient.caption(from: ""))
        XCTAssertNil(ImmichClient.caption(from: "OLYMPUS DIGITAL CAMERA         "))
        XCTAssertNil(ImmichClient.caption(from: "Sony DSC"))
    }

    /// A proxy that sends http to https: the requests after the first go straight there.
    func testARedirectedServerIsAskedWhereItReallyIs() async throws {
        RedirectedImmich.start(at: "https://192.168.1.110")
        let client = ImmichClient(root: URL(string: "http://192.168.1.110:80")!, apiKey: "k", session: RedirectedImmich.session())
        let version = try await client.connect()
        XCTAssertEqual(version, "4.0.1")
        let photos = try await client.allPhotos(album: nil, order: .newest)
        XCTAssertTrue(photos.isEmpty)
        XCTAssertEqual(RedirectedImmich.seen, ["GET http://192.168.1.110:80/api/server/version", "GET https://192.168.1.110/api/timeline/buckets key",
                                               "POST https://192.168.1.110/api/search/metadata key"])
    }

    func testTheKeyIsNotSentOutsideTheLocalNetwork() async throws {
        RedirectedImmich.start(at: "https://photos.example.com")
        let client = ImmichClient(root: URL(string: "http://192.168.1.110:80")!, apiKey: "k", session: RedirectedImmich.session())
        do {
            _ = try await client.connect()
            XCTFail("a server elsewhere must be refused")
        } catch let error as PhotoServerError {
            XCTAssertEqual(error, .notLocal)
        }
        XCTAssertEqual(RedirectedImmich.seen, ["GET http://192.168.1.110:80/api/server/version"], "without the key")
    }

    /// The days are those of the calendar, before 1970 too; the same moment is ordered by identifier.
    func testPhotosAreGroupedByCalendarDay() {
        let dates = ["1965-03-01T23:59:59Z", "1965-03-02T00:00:00Z", "1969-12-31T12:00:00Z", "1970-01-01T00:00:00Z", "2024-02-29T23:59:59.900Z",
                     "2024-02-29T00:00:00Z", "2024-02-29T00:00:00Z"]
        let photos = dates.enumerated().map { ServerPhoto(uid: "p\($0.offset)", takenAtLocal: $0.element) } + [ServerPhoto(uid: "none")]
        let groups = ServerDayGroup.grouped(photos, order: .oldest)
        XCTAssertEqual(groups.map { $0.photos.map(\.uid) }, [["p0"], ["p1"], ["p2"], ["p3"], ["p5", "p6", "p4"], ["none"]])
        for group in groups {
            for photo in group.photos { XCTAssertEqual(group.day, photo.takenDate.map(ServerDates.calendar.startOfDay)) }
        }
        XCTAssertEqual(ServerDayGroup.grouped(photos, order: .newest).map { $0.photos.map(\.uid) }, [["p4", "p5", "p6"], ["p3"], ["p2"], ["p1"], ["p0"], ["none"]])
    }

    func testAPictureImmichMadeIsNamedByItsType() {
        XCTAssertEqual(ImmichClient.renditionName("IMG_1.CR2", type: "image/jpeg"), "IMG_1.jpg")
        XCTAssertEqual(ImmichClient.renditionName("a.b.dng", type: "image/webp"), "a.b.webp")
        XCTAssertNil(ImmichClient.renditionName("moving.gif", type: "image/gif"), "not one the app reads")
        XCTAssertNil(ImmichClient.renditionName("x.jpg", type: nil))
    }

    func testAnAlbumThatSaysItsDateNeedsNoReading() {
        let date = ServerDates.parse("2025-06-06T00:00:00.000Z")
        var catalogue = ServerCatalogue(albums: [ServerAlbum(uid: "a", title: "A", photoCount: 3, newestDate: date),
                                                 ServerAlbum(uid: "b", title: "B", photoCount: 1)])
        XCTAssertEqual(catalogue.albumsNeedingDates.map(\.uid), ["b"])
        XCTAssertEqual(catalogue.date(of: catalogue.albums[0]), date)
        catalogue.setDate(date?.addingTimeInterval(86400), for: catalogue.albums[1])
        XCTAssertEqual(catalogue.listed(search: "", order: .date).map(\.uid), ["b", "a"])
    }
}

/// An Immich behind a proxy that redirects the first address elsewhere: the answers come from
/// `place`, as URLSession tells after following a redirect.
private final class RedirectedImmich: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var place = ""
    nonisolated(unsafe) private static var requests: [String] = []

    static var seen: [String] { lock.withLock { requests } }

    static func start(at place: String) {
        lock.withLock {
            self.place = place
            requests = []
        }
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RedirectedImmich.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!, path = url.path
        let key = request.value(forHTTPHeaderField: "x-api-key") == nil ? "" : " key"
        let place = Self.lock.withLock {
            Self.requests.append("\(request.httpMethod ?? "") \(url.absoluteString.prefix { $0 != "?" })\(key)")
            return Self.place
        }
        let body = switch path {
        case "/api/server/version": #"{"major": 4, "minor": 0, "patch": 1}"#
        case "/api/search/metadata": #"{"assets": {"items": [], "nextPage": null}}"#
        default: "[]"
        }
        let response = HTTPURLResponse(url: URL(string: place + path)!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
