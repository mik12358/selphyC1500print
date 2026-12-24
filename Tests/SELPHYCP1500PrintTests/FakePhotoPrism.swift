import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import SELPHYCP1500Print
import PhotoServerClient

/// A stand-in PhotoPrism server for the app's tests, answering as the real one does (the answers
/// were checked against the official Docker image, see Tests/PhotoServerClientTests): three albums,
/// four photos (a JPEG, an iPhone HEIC with PhotoPrism's JPEG of it, a RAW with its JPEG, a video).
final class FakePhotoPrism: URLProtocol {
    static let password = "abcdef-ghijkl-mnopqr-stuvwx"
    static let address = "http://192.168.1.110:2342"
    nonisolated(unsafe) static var downloads: [String] = []
    nonisolated(unsafe) static var requests = 0
    nonisolated(unsafe) static var downloadToken = "down"
    /// Files (hashes) deleted on the server.
    nonisolated(unsafe) static var deleted: Set<String> = []
    /// The lists of photos answer with an error (a busy server); the rest works.
    nonisolated(unsafe) static var photosFail = false
    static let lock = NSLock()

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakePhotoPrism.self]
        return URLSession(configuration: configuration)
    }

    static func reset() {
        lock.withLock {
            downloads = []
            requests = 0
            downloadToken = "down"
            deleted = []
            photosFail = false
            albums = initialAlbums
            photos = initialPhotos
            members = initialMembers
        }
    }

    /// Changes the library as PhotoPrism would (photos uploaded, albums edited), under the lock.
    static func change(_ body: () -> Void) { lock.withLock(body) }

    nonisolated(unsafe) static var albums = initialAlbums
    nonisolated(unsafe) static var photos = initialPhotos
    nonisolated(unsafe) static var members = initialMembers

    nonisolated(unsafe) static let initialAlbums: [[String: Any]] = [
        ["UID": "a-trip", "Title": "250601 - Viaggio", "Thumb": "h-jpeg", "PhotoCount": 2, "UpdatedAt": "2026-12-18T19:03:27Z", "Year": 0],
        ["UID": "a-iphone", "Title": "250704 - iPhone", "Thumb": "h-heic-jpg", "PhotoCount": 2, "UpdatedAt": "2026-12-18T19:03:27Z", "Year": 0],
        ["UID": "a-empty", "Title": "Vuoto", "Thumb": "", "PhotoCount": 0, "UpdatedAt": "2026-12-18T19:03:27Z", "Year": 0]
    ]

    nonisolated(unsafe) static let initialPhotos: [String: [String: Any]] = [
        "p-jpeg": ["UID": "p-jpeg", "TakenAtLocal": "2025-06-01T10:00:00Z", "TakenSrc": "meta", "PlaceCity": "Roma",
                   "PlaceState": "Lazio", "PlaceCountry": "it", "Width": 1600, "Height": 1200, "Hash": "h-jpeg",
                   "FileName": "2025/trip/img00.jpg", "Type": "image",
                   "Files": [["Name": "2025/trip/img00.jpg", "Root": "/", "Hash": "h-jpeg", "MediaType": "image", "Primary": true, "Width": 1600, "Height": 1200]]],
        "p-raw": ["UID": "p-raw", "TakenAtLocal": "2025-06-02T09:00:00Z", "Width": 6000, "Height": 4000, "Hash": "h-raw-jpg",
                  "FileName": "2025/trip/IMG_1.CR2.jpg", "Type": "raw",
                  "Files": [["Name": "2025/trip/IMG_1.CR2", "Root": "/", "Hash": "h-raw", "MediaType": "raw", "Primary": false, "Width": 6000, "Height": 4000],
                            ["Name": "2025/trip/IMG_1.CR2.jpg", "Root": "sidecar", "Hash": "h-raw-jpg", "MediaType": "image", "Primary": true, "Width": 6000, "Height": 4000]]],
        "p-heic": ["UID": "p-heic", "TakenAtLocal": "2025-07-04T12:00:00Z", "TakenSrc": "manual", "PlaceCity": "Unknown",
                   "PlaceState": "Unknown", "PlaceCountry": "fr", "Width": 400, "Height": 300, "Hash": "h-heic-jpg",
                   "FileName": "2025/iphone.heic.jpg", "Type": "image", "Private": true,
                   "Files": [["Name": "2025/iphone.heic.jpg", "Root": "sidecar", "Hash": "h-heic-jpg", "MediaType": "image", "Primary": true, "Width": 400, "Height": 300],
                             ["Name": "2025/iphone.heic", "Root": "/", "Hash": "h-heic", "MediaType": "image", "Primary": false, "Width": 400, "Height": 300]]],
        "p-video": ["UID": "p-video", "TakenAtLocal": "2025-07-04T13:00:00Z", "Hash": "h-video-jpg", "Type": "video",
                    "Files": [["Name": "clip.mp4", "Root": "/", "Hash": "h-video", "MediaType": "video"]]]
    ]

    /// What only a photo's own page says: where its title and caption come from.
    static let details: [String: [String: String]] = [
        "p-jpeg": ["Title": "Tramonto al mare", "TitleSrc": "manual", "Caption": "", "CaptionSrc": ""],
        "p-raw": ["Title": "Img 1 / 2025", "TitleSrc": "", "Caption": "Con i nonni\nseconda riga", "CaptionSrc": "manual"],
        "p-heic": ["Title": "Seashore / 2025", "TitleSrc": "", "Caption": "OLYMPUS DIGITAL CAMERA", "CaptionSrc": "meta"]
    ]

    static let initialMembers: [String: [String]] = ["a-trip": ["p-jpeg", "p-raw"], "a-iphone": ["p-heic", "p-video"], "a-empty": []]

    /// A small JPEG (thumbnails, and the downloaded "originals").
    static let jpeg: Data = {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, body, headers) = Self.lock.withLock { Self.requests += 1; return Self.answer(request) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func json(_ object: Any, _ headers: [String: String] = [:]) -> (Int, Data, [String: String]) {
        (200, try! JSONSerialization.data(withJSONObject: object), headers)
    }

    private static func answer(_ request: URLRequest) -> (Int, Data, [String: String]) {
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let authorised = request.value(forHTTPHeaderField: "Authorization") == "Bearer \(password)"
        let path = components.path
        if path == "/api/v1/status" { return json(["status": "operational"]) }
        if path == "/api/v1/config" {
            return authorised ? json(["version": "261029-fake", "previewToken": "prev", "downloadToken": downloadToken,
                                      "count": ["photos": photos.count, "albums": albums.count]]) : json(["version": "261029-fake"])
        }
        if path.hasPrefix("/api/v1/t/") {
            return path.contains("/prev/") ? (200, jpeg, ["Content-Type": "image/jpeg"]) : (403, Data(), [:])
        }
        if path.hasPrefix("/api/v1/dl/") {
            guard query["t"] == downloadToken else { return (403, Data(), [:]) }
            if deleted.contains((path as NSString).lastPathComponent) { return (404, Data(), [:]) }
            downloads.append(String(path.dropFirst("/api/v1/dl/".count)))
            return (200, jpeg, ["Content-Type": "application/octet-stream"])
        }
        guard authorised else { return (401, Data(#"{"error":"Please log in to your account"}"#.utf8), [:]) }
        if path == "/api/v1/albums" {
            let offset = Int(query["offset"] ?? "0") ?? 0
            return json(offset == 0 ? albums : [], ["X-Count": String(offset == 0 ? albums.count : 0)])
        }
        if path == "/api/v1/photos" {
            if photosFail, query["count"] != "1" { return (500, Data(), [:]) }
            var uids = query["s"].map { members[$0] ?? [] } ?? Array(photos.keys)
            let taken = { (uid: String) in photos[uid]?["TakenAtLocal"] as? String ?? "" }
            let added = { (uid: String) in photos[uid]?["CreatedAt"] as? String ?? "" }
            switch query["order"] {
            case "newest": uids.sort { taken($0) > taken($1) }
            case "added": uids.sort { (added($0), $0) > (added($1), $1) }
            default: uids.sort { taken($0) < taken($1) }
            }
            let offset = Int(query["offset"] ?? "0") ?? 0, count = Int(query["count"] ?? "100") ?? 100
            let page = Array(uids.dropFirst(offset).prefix(count))
            return json(page.compactMap { photos[$0] }, ["X-Count": String(page.count)])
        }
        if path.hasPrefix("/api/v1/photos/") {
            let uid = String(path.dropFirst("/api/v1/photos/".count))
            guard var photo = photos[uid] else { return (404, Data(), [:]) }
            for (key, value) in details[uid] ?? [:] { photo[key] = value }
            return json(photo)
        }
        return (404, Data(), [:])
    }
}
