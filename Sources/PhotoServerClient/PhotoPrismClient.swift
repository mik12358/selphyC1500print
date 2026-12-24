import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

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
        try await ServerRequests.data(for: request, in: session)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T { try ServerRequests.decode(type, data) }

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
        guard !appPassword.isEmpty else { throw PhotoServerError.noPassword }
        let (data, _) = try await send(request(url("config")))
        let config = try decode(PhotoPrismConfig.self, data)
        guard !config.previewToken.isEmpty, !config.downloadToken.isEmpty else { throw PhotoServerError.unauthorized }
        return config
    }

    /// One batch of the manual albums, by name.
    public func albums(offset: Int, count: Int = PhotoPrismClient.albumBatch) async throws -> [ServerAlbum] {
        let (data, _) = try await send(request(url("albums", [("count", String(count)), ("offset", String(offset)),
                                                             ("type", "album"), ("order", "name")])))
        return try decode([ServerAlbum].self, data)
    }

    /// Every manual album (read in batches).
    public func allAlbums() async throws -> [ServerAlbum] {
        var all: [ServerAlbum] = [], offset = 0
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
    public func photos(album: String?, order: PhotoServerOrder, offset: Int,
                       count: Int = PhotoPrismClient.photoBatch) async throws -> (photos: [ServerPhoto], next: Int?) {
        var query = [("count", String(count)), ("offset", String(offset)), ("merged", "true"), ("order", order.rawValue)]
        if let album { query.append(("s", album)) }
        let (data, http) = try await send(request(url("photos", query)))
        let photos = try decode([ServerPhoto].self, data)
        let rows = (http.value(forHTTPHeaderField: "X-Count").flatMap { Int($0) }) ?? photos.count
        return (photos, rows >= count && rows > 0 ? offset + rows : nil)
    }

    /// Every photo of an album (or of the library), videos left out. `received` is told the
    /// photos read so far after each page, so that a long list shows while it is read.
    public func allPhotos(album: String?, order: PhotoServerOrder,
                          received: (@Sendable ([ServerPhoto]) async -> Void)? = nil) async throws -> [ServerPhoto] {
        var all: [ServerPhoto] = [], seen = Set<String>(), offset: Int? = 0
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
        let latest = try decode([ServerPhoto].self, data).first?.uid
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
        try await ServerRequests.finding { try await ServerRequests.download(request(url, authenticated: false), in: session).0 }
    }
}

/// A PhotoPrism server as the app browses it: the client with the tokens of the thumbnails and
/// downloads, read when connecting and again when the server refuses the ones on hand (it was
/// restarted).
public final class PhotoPrismServer: PhotoServer {
    public let client: PhotoPrismClient
    private let tokens = Tokens()

    public init(root: URL, appPassword: String, session: URLSession = .shared) {
        client = PhotoPrismClient(root: root, appPassword: appPassword, session: session)
    }

    private actor Tokens {
        private(set) var config: PhotoPrismConfig?
        /// The thumbnails' addresses changed, and `libraryMark` has not said it yet.
        private var moved = false

        func keep(_ new: PhotoPrismConfig) {
            if let config, config.previewToken != new.previewToken { moved = true }
            config = new
        }

        func takeMoved() -> Bool {
            defer { moved = false }
            return moved
        }
    }

    private func config() async throws -> PhotoPrismConfig {
        if let config = await tokens.config { return config }
        let read = try await client.config()
        await tokens.keep(read)
        return read
    }

    public func isReady() async throws -> Bool { try await client.status() }

    public func connect() async throws -> String {
        let config = try await client.config()
        await tokens.keep(config)
        return config.version
    }

    public func allAlbums() async throws -> [ServerAlbum] { try await client.allAlbums() }

    public func allPhotos(album: String?, order: PhotoServerOrder,
                          received: (@Sendable ([ServerPhoto]) async -> Void)?) async throws -> [ServerPhoto] {
        try await client.allPhotos(album: album, order: order, received: received)
    }

    public func newestPhotoDate(album: String) async throws -> Date? { try await client.newestPhotoDate(album: album) }

    public func libraryMark() async throws -> ServerLibraryMark {
        let mark = try await client.libraryMark()
        await tokens.keep(mark.config)
        let moved = await tokens.takeMoved()
        return ServerLibraryMark(content: [mark.latestAdded ?? ""] + mark.counts.map { $0.map(String.init) ?? "" }, thumbnailsMoved: moved)
    }

    /// The file printed is asked for by its hash: a changed one is not found under the old hash.
    public func current(_ photo: ServerPhoto) async throws -> ServerPhoto { photo }

    public func personalCaption(of photo: ServerPhoto) async -> String? {
        // On a page of its own; none if it cannot be read.
        (try? await client.details(of: photo.uid))?.personalCaption
    }

    public func thumbnail(_ hash: String, size: ThumbnailSize) async throws -> Data {
        let name = switch size {
        case .cover: "tile_224"
        case .grid: "fit_720"
        case .large: "fit_1920"
        }
        return try await client.data(at: client.thumbnailURL(hash: hash, size: name, previewToken: config().previewToken))
    }

    public func download(_ file: ServerFile, of photo: ServerPhoto) async throws -> (location: URL, name: String) {
        let token = try await config().downloadToken
        do {
            return (try await client.download(client.downloadURL(hash: file.hash, downloadToken: token)), file.fileName)
        } catch let error as PhotoServerError where error == .forbidden || error == .unauthorized {
            // Another download may have read the new token already.
            var fresh = try await config()
            if fresh.downloadToken == token {
                fresh = try await client.config()
                await tokens.keep(fresh)
            }
            return (try await client.download(client.downloadURL(hash: file.hash, downloadToken: fresh.downloadToken)), file.fileName)
        }
    }
}
