import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a request to PhotoPrism failed. The app turns each case into a sentence in the user's
/// language.
public enum PhotoPrismError: Error, Equatable, Sendable {
    /// The address cannot be read as http://host[:port].
    case badAddress
    /// The address is not on the local network (only local servers are allowed).
    case notLocal
    /// No app password given.
    case noPassword
    /// The server could not be reached (with the system's description).
    case unreachable(String)
    /// The request took too long.
    case timedOut
    /// 401: the app password is wrong, expired or revoked.
    case unauthorized
    /// 403: the app password's scope does not allow the albums and photos.
    case forbidden
    /// Another HTTP status.
    case http(Int)
    /// The answer is not what PhotoPrism sends.
    case invalidResponse
}

/// The address of a PhotoPrism server on the local network, and the checks on it.
public enum PhotoPrismAddress {
    /// The server's root URL from what the user typed: "192.168.1.110:2342", "http://nas.local:2342/",
    /// "http://photos:2342/library/browse" all give "http://host:port". Only http and https.
    public static func normalized(_ text: String) -> URL? {
        var typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        if !typed.lowercased().hasPrefix("http://") && !typed.lowercased().hasPrefix("https://") {
            guard !typed.contains("://") else { return nil }   // another scheme
            typed = "http://" + typed
        }
        guard let components = URLComponents(string: typed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              host.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F }) else { return nil }
        var root = URLComponents()
        root.scheme = scheme
        root.host = host
        root.port = components.port
        return root.url
    }

    /// Whether `host` is on the local network: a private or link-local IPv4 or IPv6 address,
    /// the computer itself, a name without dots or a ".local" name (Bonjour) or ".lan"/".home.arpa".
    public static func isLocal(host rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa")
            || host.hasSuffix(".internal") { return true }
        if let octets = ipv4(host) {
            switch (octets[0], octets[1]) {
            case (10, _), (127, _), (192, 168), (169, 254): return true
            case (172, 16...31): return true
            case (100, 64...127): return true      // carrier-grade NAT, used by some VPNs (Tailscale)
            default: return false
            }
        }
        if host.contains(":") {
            return host == "::1" || host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd")
        }
        // A name without dots (e.g. "nas"): resolved on the local network only.
        return !host.contains(".") && !host.isEmpty && !host.allSatisfy(\.isNumber)
    }

    private static func ipv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber) else { return nil }
            return Int(part).flatMap { $0 <= 255 ? $0 : nil }
        }
        return numbers.count == 4 ? numbers : nil
    }

    /// The server's root for `text`, or why it cannot be used.
    public static func check(_ text: String) -> Result<URL, PhotoPrismError> {
        guard let url = normalized(text), let host = url.host else { return .failure(.badAddress) }
        return isLocal(host: host) ? .success(url) : .failure(.notLocal)
    }
}

/// The photo order PhotoPrism knows (an unknown value is refused with 400).
public enum PhotoPrismPhotoOrder: String, Sendable, CaseIterable {
    case oldest, newest
}

/// A mark of the whole library's content: when it changes, photos were added or removed.
public struct PhotoPrismLibraryMark: Equatable, Sendable {
    static let countedKeys = ["photos", "videos", "files", "archived", "private", "hidden"]

    public var latestAdded: String?
    public var counts: [Int?]
    /// The configuration read with it (fresh tokens).
    public var config: PhotoPrismConfig

    public init(latestAdded: String?, counts: [Int?], config: PhotoPrismConfig) {
        self.latestAdded = latestAdded
        self.counts = counts
        self.config = config
    }

    /// Equal when the library holds the same photos (the tokens do not count).
    public static func == (a: Self, b: Self) -> Bool { a.latestAdded == b.latestAdded && a.counts == b.counts }
}

/// The PhotoPrism REST API (/api/v1), read only: the app never changes anything on the server.
/// Authenticated by an app password sent as a bearer token; the preview and download tokens come
/// from /config.
public final class PhotoPrismClient: Sendable {
    public let root: URL
    private let appPassword: String
    private let session: URLSession
    private let timeout: TimeInterval

    /// Batch of albums read at a time.
    public static let albumBatch = 500
    /// Batch of photos read at a time.
    public static let photoBatch = 500

    /// A session of its own for PhotoPrism: no shared cache (the app keeps the thumbnails itself),
    /// a few connections at a time.
    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }

    public init(root: URL, appPassword: String, session: URLSession = .shared, timeout: TimeInterval = 20) {
        self.root = root
        self.appPassword = appPassword
        self.session = session
        self.timeout = timeout
    }

    // MARK: Requests

    private func url(_ path: String, _ query: [(String, String)] = []) -> URL {
        var components = URLComponents(url: root, resolvingAgainstBaseURL: false)!
        components.path = "/api/v1/" + path
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        return components.url!
    }

    private func request(_ url: URL, authenticated: Bool = true) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated { request.setValue("Bearer \(appPassword)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// Sends the request; the data and the HTTP answer, or the error by kind.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .timedOut { throw PhotoPrismError.timedOut }
            if error.code == .cancelled { throw CancellationError() }
            throw PhotoPrismError.unreachable(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw PhotoPrismError.invalidResponse }
        switch http.statusCode {
        case 200..<300: return (data, http)
        case 401: throw PhotoPrismError.unauthorized
        case 403: throw PhotoPrismError.forbidden
        default: throw PhotoPrismError.http(http.statusCode)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw PhotoPrismError.invalidResponse }
    }

    // MARK: API

    /// Whether a PhotoPrism answers at this address (no password needed).
    public func status() async throws -> Bool {
        let (data, _) = try await send(request(url("status"), authenticated: false))
        struct Status: Decodable { var status: String? }
        return try decode(Status.self, data).status == "operational"
    }

    /// The tokens for thumbnails and downloads. PhotoPrism answers /config without a valid
    /// password too, but without the tokens: then the password was refused.
    public func config() async throws -> PhotoPrismConfig {
        guard !appPassword.isEmpty else { throw PhotoPrismError.noPassword }
        let (data, _) = try await send(request(url("config")))
        let config = try decode(PhotoPrismConfig.self, data)
        guard !config.previewToken.isEmpty, !config.downloadToken.isEmpty else { throw PhotoPrismError.unauthorized }
        return config
    }

    /// One batch of the manual albums, by name.
    public func albums(offset: Int, count: Int = PhotoPrismClient.albumBatch) async throws -> [PhotoPrismAlbum] {
        let (data, _) = try await send(request(url("albums", [("count", String(count)), ("offset", String(offset)),
                                                             ("type", "album"), ("order", "name")])))
        return try decode([PhotoPrismAlbum].self, data)
    }

    /// Every manual album (read in batches).
    public func allAlbums() async throws -> [PhotoPrismAlbum] {
        var all: [PhotoPrismAlbum] = [], offset = 0
        while true {
            try Task.checkCancellation()
            let batch = try await albums(offset: offset)
            all += batch
            if batch.count < Self.albumBatch { return all }
            offset += batch.count
        }
    }

    /// One page of photos (of an album when `album` is given), with the offset of the next page
    /// (nil: the last one). With merged files `count` counts file rows, so the next offset comes
    /// from the X-Count header, never from the number of photos received.
    public func photos(album: String?, order: PhotoPrismPhotoOrder, offset: Int,
                       count: Int = PhotoPrismClient.photoBatch) async throws -> (photos: [PhotoPrismPhoto], next: Int?) {
        var query = [("count", String(count)), ("offset", String(offset)), ("merged", "true"), ("order", order.rawValue)]
        if let album { query.append(("s", album)) }
        let (data, http) = try await send(request(url("photos", query)))
        let photos = try decode([PhotoPrismPhoto].self, data)
        let rows = (http.value(forHTTPHeaderField: "X-Count").flatMap { Int($0) }) ?? photos.count
        return (photos, rows >= count && rows > 0 ? offset + rows : nil)
    }

    /// Every photo of an album (or of the library), videos left out. `received` is told the
    /// photos read so far after each page, so that a long list shows while it is read.
    public func allPhotos(album: String?, order: PhotoPrismPhotoOrder,
                          received: (@Sendable ([PhotoPrismPhoto]) async -> Void)? = nil) async throws -> [PhotoPrismPhoto] {
        var all: [PhotoPrismPhoto] = [], seen = Set<String>(), offset: Int? = 0
        while let current = offset {
            try Task.checkCancellation()
            let page = try await photos(album: album, order: order, offset: current)
            for photo in page.photos where !photo.isVideo && seen.insert(photo.uid).inserted { all.append(photo) }
            offset = page.next
            if offset != nil, let received { await received(all) }
        }
        return all
    }

    /// The date of an album: when its newest photo was taken (manual albums have no date of their
    /// own: their year, month and day are 0). nil for an empty album or undated photos.
    public func newestPhotoDate(album: String) async throws -> Date? {
        let page = try await photos(album: album, order: .newest, offset: 0, count: 1)
        return page.photos.first?.takenDate
    }

    /// A photo's own page: where its title and caption come from (the lists do not say).
    public func details(of photo: String) async throws -> PhotoPrismPhotoDetails {
        let (data, _) = try await send(request(url("photos/\(photo)")))
        return try decode(PhotoPrismPhotoDetails.self, data)
    }

    /// What changes when photos are added to or removed from the library: the photo added last
    /// (`order=added`) and the numbers of photos, files and archived or private photos. Two
    /// light requests, to look for changes every few minutes.
    public func libraryMark() async throws -> PhotoPrismLibraryMark {
        let config = try await config()
        let (data, _) = try await send(request(url("photos", [("count", "1"), ("offset", "0"), ("merged", "true"), ("order", "added")])))
        let latest = try decode([PhotoPrismPhoto].self, data).first?.uid
        return PhotoPrismLibraryMark(latestAdded: latest, counts: PhotoPrismLibraryMark.countedKeys.map { config.counts[$0] }, config: config)
    }

    /// A thumbnail: "tile_224" or "tile_500" (square), "fit_720", "fit_1280"... The token is in the
    /// URL, no password needed.
    public func thumbnailURL(hash: String, size: String, previewToken: String) -> URL {
        url("t/\(hash)/\(previewToken)/\(size)")
    }

    /// The original file (or any file of a photo) by its hash.
    public func downloadURL(hash: String, downloadToken: String) -> URL {
        url("dl/\(hash)", [("t", downloadToken)])
    }

    /// The bytes behind a thumbnail or download URL.
    public func data(at url: URL) async throws -> Data {
        try await send(request(url, authenticated: false)).0
    }

    /// Downloads a file to a temporary location of the system; the caller moves it.
    public func download(_ url: URL) async throws -> URL {
        let location: URL, response: URLResponse
        do {
            (location, response) = try await session.download(for: request(url, authenticated: false))
        } catch let error as URLError {
            if error.code == .timedOut { throw PhotoPrismError.timedOut }
            if error.code == .cancelled { throw CancellationError() }
            throw PhotoPrismError.unreachable(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw PhotoPrismError.invalidResponse }
        switch http.statusCode {
        case 200..<300: return location
        case 401: throw PhotoPrismError.unauthorized
        case 403: throw PhotoPrismError.forbidden
        default: throw PhotoPrismError.http(http.statusCode)
        }
    }
}
