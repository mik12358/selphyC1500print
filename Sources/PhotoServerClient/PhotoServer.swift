import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a request to a photo server failed. The app turns each case into a sentence in the user's
/// language.
public enum PhotoServerError: Error, Equatable, Sendable {
    /// The address cannot be read as http://host[:port].
    case badAddress
    /// The address is not on the local network (only local servers are allowed).
    case notLocal
    /// No app password or API key given.
    case noPassword
    /// The server could not be reached (with the system's description).
    case unreachable(String)
    /// The request took too long.
    case timedOut
    /// 401: the app password or API key is wrong, expired or revoked.
    case unauthorized
    /// 403: what the app password or API key is allowed to do does not include the request.
    case forbidden
    /// The photo asked for is no longer on the server.
    case gone
    /// Another HTTP status.
    case http(Int)
    /// The answer is not what the server's program sends.
    case invalidResponse
    /// The server's version (given) is older than the app supports.
    case tooOld(String)
}

/// The address of a photo server on the local network, and the checks on it.
public enum PhotoServerAddress {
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
    public static func check(_ text: String) -> Result<URL, PhotoServerError> {
        guard let url = normalized(text), let host = url.host else { return .failure(.badAddress) }
        return isLocal(host: host) ? .success(url) : .failure(.notLocal)
    }
}

/// The order of the photos: the names PhotoPrism knows (it refuses an unknown one with 400).
public enum PhotoServerOrder: String, Sendable, CaseIterable {
    case oldest, newest
}

/// A photo server the app reads: PhotoPrism or Immich. Read only: nothing on the server is ever
/// changed. The albums, photos and files are described the same way for both (`ServerAlbum`,
/// `ServerPhoto`, `ServerFile`), so that the app browses them with the same views.
public protocol PhotoServer: AnyObject, Sendable {
    /// Whether the program expected answers at this address (no password needed).
    func isReady() async throws -> Bool
    /// Checks the password or key and reads what the other requests need; the server's version.
    func connect() async throws -> String
    func allAlbums() async throws -> [ServerAlbum]
    /// Every photo of an album (or of the library), videos left out. `received` is told the
    /// photos read so far after each page, so that a long list shows while it is read.
    func allPhotos(album: String?, order: PhotoServerOrder,
                   received: (@Sendable ([ServerPhoto]) async -> Void)?) async throws -> [ServerPhoto]
    /// When the newest photo of an album was taken: asked only for the albums that do not say it.
    func newestPhotoDate(album: String) async throws -> Date?
    /// What the library holds now, in a few light requests: to notice photos added or removed.
    func libraryMark() async throws -> ServerLibraryMark
    /// The photo as it is on the server now: the one on hand may have been read before it was
    /// edited there (what prints, then, is another file).
    func current(_ photo: ServerPhoto) async throws -> ServerPhoto
    /// The caption written for a photo by a person, if any.
    func personalCaption(of photo: ServerPhoto) async -> String?
    /// A picture of a photo or album cover (`ServerPhoto.hash`, `ServerAlbum.thumb`).
    func thumbnail(_ hash: String, size: ThumbnailSize) async throws -> Data
    /// Downloads the file to print to a temporary location, which the caller moves; with the
    /// name to give it.
    func download(_ file: ServerFile, of photo: ServerPhoto) async throws -> (location: URL, name: String)
}

/// The pictures the app shows.
public enum ThumbnailSize: String, Sendable, CaseIterable {
    /// An album cover in the sidebar.
    case cover
    /// A photo in the grid.
    case grid
    /// A photo on its own.
    case large
}

/// A mark of the whole library's content: when it changes, photos were added or removed.
public struct ServerLibraryMark: Equatable, Sendable {
    public var content: [String]
    /// Whether the addresses of the thumbnails changed since the last look (new tokens).
    public var thumbnailsMoved: Bool

    public init(content: [String], thumbnailsMoved: Bool = false) {
        self.content = content
        self.thumbnailsMoved = thumbnailsMoved
    }

    /// Equal when the library holds the same photos.
    public static func == (a: Self, b: Self) -> Bool { a.content == b.content }
}

/// The HTTP requests of the photo servers' clients, with the errors by kind.
public enum ServerRequests {
    /// A session of its own for the photo servers: no shared cache (the app keeps the thumbnails
    /// itself), a few connections at a time.
    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }

    static func data(for request: URLRequest, in session: URLSession) async throws -> (Data, HTTPURLResponse) {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw kind(of: error) }
        return (data, try checked(response))
    }

    /// Downloads to a temporary location of the system.
    static func download(_ request: URLRequest, in session: URLSession) async throws -> (URL, HTTPURLResponse) {
        let location: URL, response: URLResponse
        do { (location, response) = try await session.download(for: request) } catch { throw kind(of: error) }
        do { return (location, try checked(response)) } catch {
            try? FileManager.default.removeItem(at: location)
            throw error
        }
    }

    /// Runs a request for one photo: the statuses that mean that it is not there any more are `gone`.
    static func finding<T>(goneFor statuses: Set<Int> = [404], _ request: () async throws -> T) async throws -> T {
        do { return try await request() } catch PhotoServerError.http(let status) where statuses.contains(status) { throw PhotoServerError.gone }
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw PhotoServerError.invalidResponse }
    }

    private static func kind(of error: Error) -> Error {
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .timedOut: return PhotoServerError.timedOut
        case .cancelled: return CancellationError()
        default: return PhotoServerError.unreachable(error.localizedDescription)
        }
    }

    private static func checked(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw PhotoServerError.invalidResponse }
        switch http.statusCode {
        case 200..<300: return http
        case 401: throw PhotoServerError.unauthorized
        case 403: throw PhotoServerError.forbidden
        default: throw PhotoServerError.http(http.statusCode)
        }
    }
}
