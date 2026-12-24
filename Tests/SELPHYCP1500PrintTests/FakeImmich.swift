import Foundation
@testable import SELPHYCP1500Print

/// A stand-in Immich server for the app's tests, answering as the real one does (the answers were
/// checked against the official Docker image, see Tests/PhotoServerClientTests): two albums and
/// four photos (a JPEG, an iPhone HEIC, a RAW, a JPEG cropped in Immich).
final class FakeImmich: URLProtocol {
    static let key = "test-key"
    static let address = "http://192.168.1.110:2283"
    static let lock = NSLock()
    nonisolated(unsafe) static var downloads: [String] = []
    nonisolated(unsafe) static var requests = 0
    nonisolated(unsafe) static var major = 4
    /// A proxy that answers "not found" for a server that is not running.
    nonisolated(unsafe) static var isStopped = false
    /// How many times an edited photo is still answered with its original (its file is being made).
    nonisolated(unsafe) static var editsPending = 0
    nonisolated(unsafe) static var assets = initialAssets

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeImmich.self]
        return URLSession(configuration: configuration)
    }

    static func reset() {
        lock.withLock {
            downloads = []
            requests = 0
            major = 4
            isStopped = false
            editsPending = 0
            assets = initialAssets
        }
    }

    private static func asset(_ id: String, _ name: String, _ taken: String, _ width: Int, _ height: Int, edited: Bool = false,
                              exif: [String: Any] = [:]) -> [String: Any] {
        ["id": id, "originalFileName": name, "localDateTime": taken, "width": width, "height": height, "isEdited": edited,
         "thumbhash": "1QcSHQRnh493V4dIh4eXh1h4kJUI", "type": "IMAGE", "isFavorite": false, "visibility": "timeline",
         "updatedAt": "2026-12-20T00:00:00.000Z",
         "exifInfo": exif.merging(["description": "", "fileSizeInByte": FakePhotoPrism.jpeg.count]) { a, _ in a }]
    }

    nonisolated(unsafe) static let initialAssets: [[String: Any]] = [
        asset("i-heic", "iphone.heic", "2025-07-04T12:00:00.000Z", 4032, 3024,
              exif: ["make": "Apple", "model": "iPhone 16", "city": NSNull(), "country": "France"]),
        asset("i-edited", "crop.jpg", "2025-06-03T12:00:00.000Z", 1200, 800, edited: true),
        asset("i-raw", "IMG_1.CR2", "2025-06-02T09:00:00.000Z", 6000, 4000, exif: ["make": "Canon", "description": "OLYMPUS DIGITAL CAMERA"]),
        asset("i-jpeg", "img00.jpg", "2025-06-01T10:00:00.000Z", 1600, 1200,
              exif: ["city": "Rome", "state": "Lazio", "country": "Italy", "description": "Tramonto al mare\nCon i nonni"])
    ]
    /// The photo cropped in Immich (nil: its edits undone).
    static func edit(_ id: String, _ when: String?) {
        lock.withLock {
            for index in assets.indices where assets[index]["id"] as? String == id {
                assets[index]["isEdited"] = when != nil
                assets[index]["updatedAt"] = when ?? "2026-12-23T00:00:00.000Z"
            }
        }
    }

    static let trip = ["i-edited", "i-raw", "i-jpeg"]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, body, type) = Self.lock.withLock { Self.requests += 1; return Self.answer(request) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func json(_ object: Any, status: Int = 200) -> (Int, Data, String) {
        (status, try! JSONSerialization.data(withJSONObject: object), "application/json")
    }

    /// URLSession hands a request's body to a URLProtocol as a stream.
    private static func body(of request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private static func answer(_ request: URLRequest) -> (Int, Data, String) {
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let path = components.path
        if isStopped { return json(["message": "Not found"], status: 404) }
        if path == "/api/server/ping" { return json(["res": "pong"]) }
        if path == "/api/server/version" { return json(["major": major, "minor": 0, "patch": 1, "prerelease": NSNull()]) }
        guard request.value(forHTTPHeaderField: "x-api-key") == key else { return json(["message": "Invalid API key"], status: 401) }
        switch path {
        case "/api/albums":
            return json([["id": "l-empty", "albumName": "Vuoto", "albumThumbnailAssetId": NSNull(), "assetCount": 0,
                          "updatedAt": "2026-12-23T16:09:22.193Z"],
                         ["id": "l-trip", "albumName": "250601 - Viaggio", "albumThumbnailAssetId": "i-jpeg", "assetCount": trip.count,
                          "endDate": "2025-06-03T00:00:00.000Z", "updatedAt": "2026-12-23T16:09:22.161Z"]])
        case "/api/timeline/buckets":
            let months = Dictionary(grouping: assets) { String(($0["localDateTime"] as? String ?? "").prefix(7)) }
            return json(months.sorted { $0.key > $1.key }.map { ["timeBucket": $0.key + "-01", "count": $0.value.count] })
        case "/api/search/metadata":
            let search = body(of: request)
            var found = assets
            if let album = (search["albumIds"] as? [String])?.first { found = album == "l-trip" ? assets.filter { trip.contains($0["id"] as? String ?? "") } : [] }
            if search["order"] as? String == "asc" { found.reverse() }
            return json(["assets": ["count": found.count, "items": found, "nextPage": NSNull(), "nextCursor": NSNull()]])
        default:
            let parts = path.split(separator: "/").map(String.init)      // api, assets, id, (original or thumbnail)
            if parts.count == 3, parts[1] == "assets", let asset = assets.first(where: { $0["id"] as? String == parts[2] }) { return json(asset) }
            guard parts.count == 4, parts[1] == "assets", assets.contains(where: { $0["id"] as? String == parts[2] }) else {
                return json(["message": "Not found or no asset.read access"], status: 400)
            }
            let size = query["size"].map { "?" + $0 } ?? "", edited = query["edited"].map { _ in " edited" } ?? ""
            if parts[3] == "original" || size == "?fullsize" { downloads.append(parts[2] + " " + parts[3] + size + edited) }
            if !edited.isEmpty, editsPending > 0 {
                editsPending -= 1
                return (200, FakePhotoPrism.jpeg, "image/jpeg")
            }
            // The original and each edit are different files.
            let edit = (assets.first { $0["id"] as? String == parts[2] }?["updatedAt"] as? String).map { Data($0.utf8) } ?? Data()
            return (200, FakePhotoPrism.jpeg + (edited.isEmpty ? Data() : edit), "image/jpeg")
        }
    }
}
