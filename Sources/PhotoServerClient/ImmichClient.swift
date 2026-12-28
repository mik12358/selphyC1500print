import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The Immich REST API (/api), read only: the app never changes anything on the server.
/// Authenticated by an API key sent as `x-api-key`; it needs only the permissions `permissions`.
/// Versions 3 and 4 (checked against 3.4.3 and 4.0.1).
public final class ImmichClient: PhotoServer, @unchecked Sendable {
    public let root: URL
    /// Where the requests go: `root`, or where it redirects (see `connect`).
    /// Guarded by `lock` (`Mutex` would need macOS 15): the only thing here that changes.
    private var base: URL {
        get { lock.withLock { redirected } }
        set { lock.withLock { redirected = newValue } }
    }
    private var redirected: URL
    private let lock = NSLock()
    private let apiKey: String
    private let session: URLSession
    private let timeout: TimeInterval

    /// What the API key must be allowed to do: read the albums and photos, show them, download
    /// the originals.
    public static let permissions = ["album.read", "asset.read", "asset.view", "asset.download"]
    /// The oldest major version whose answers the app knows.
    public static let oldestVersion = 3
    /// Photos read at a time (the most Immich gives).
    public static let photoBatch = 1000

    public init(root: URL, apiKey: String, session: URLSession = .shared, timeout: TimeInterval = 30) {
        self.root = root
        redirected = root
        self.apiKey = apiKey
        self.session = session
        self.timeout = timeout
    }

    // MARK: Requests

    private func request(_ path: String, _ query: [(String, String)] = [], body: Data? = nil, authenticated: Bool = true) -> URLRequest {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.path = "/api/" + path
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        if authenticated { request.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func read<T: Decodable>(_ type: T.Type, _ request: URLRequest) async throws -> T {
        try ServerRequests.decode(type, try await ServerRequests.data(for: request, in: session).0)
    }

    // MARK: API

    /// Whether an Immich answers at this address (no key needed).
    public func isReady() async throws -> Bool {
        struct Ping: Decodable { var res: String? }
        return try await read(Ping.self, request("server/ping", authenticated: false)).res == "pong"
    }

    /// The server's version, once it is one the app knows and the key was accepted.
    /// The first request goes without the key and tells where the server really is: a proxy may
    /// redirect http to https, and a redirected search would arrive without its question (POST
    /// becomes GET). The key is never sent outside the local network.
    public func connect() async throws -> String {
        guard !apiKey.isEmpty else { throw PhotoServerError.noPassword }
        struct Version: Decodable { var major: Int, minor: Int, patch: Int }
        base = root
        let (data, http) = try await ServerRequests.data(for: request("server/version", authenticated: false), in: session)
        let version = try ServerRequests.decode(Version.self, data)
        if let answered = http.url.flatMap({ PhotoServerAddress.normalized($0.absoluteString) }), answered != root {
            guard PhotoServerAddress.isLocal(host: answered.host ?? "") else { throw PhotoServerError.notLocal }
            base = answered
        }
        let text = "\(version.major).\(version.minor).\(version.patch)"
        guard version.major >= Self.oldestVersion else { throw PhotoServerError.tooOld(text) }
        // The version needs no key: the lightest request that does.
        _ = try await buckets()
        return text
    }

    /// The user's albums and those shared with them.
    public func allAlbums() async throws -> [ServerAlbum] {
        try await read([Album].self, request("albums")).map(\.album)
    }

    /// One page of photos, the first being 1, with the number of the next (nil: the last one).
    /// An album gives all its photos; the library those of Immich's timeline (without the
    /// archive and the locked folder, with the partners' photos the user shows there).
    public func photos(album: String?, order: PhotoServerOrder, page: Int,
                       count: Int = ImmichClient.photoBatch) async throws -> (photos: [ServerPhoto], next: Int?) {
        let search = Search(albumIds: album.map { [$0] }, visibility: album == nil ? "timeline" : nil,
                            order: order == .newest ? "desc" : "asc", page: page, size: count)
        let answer = try await read(SearchAnswer.self, request("search/metadata", body: JSONEncoder().encode(search)))
        return (answer.assets.items.map(\.photo), answer.assets.nextPage.flatMap { Int($0) })
    }

    public func allPhotos(album: String?, order: PhotoServerOrder,
                          received: (@Sendable ([ServerPhoto]) async -> Void)? = nil) async throws -> [ServerPhoto] {
        var all: [ServerPhoto] = [], seen = Set<String>(), next: Int? = 1, reported = 0
        while let page = next {
            try Task.checkCancellation()
            let read = try await photos(album: album, order: order, page: page)
            for photo in read.photos where seen.insert(photo.uid).inserted { all.append(photo) }
            // Always forward, whatever the answer says.
            next = read.next.flatMap { $0 > page ? $0 : nil }
            // The first pages one by one, then less and less often: showing tens of thousands of
            // photos again at every page would take longer than reading them.
            if next != nil, let received, all.count >= reported + reported / 4 {
                reported = all.count
                await received(all)
            }
        }
        return all
    }

    /// Never needed: Immich gives the date with each album that has photos.
    public func newestPhotoDate(album: String) async throws -> Date? {
        try await photos(album: album, order: .newest, page: 1, count: 1).photos.first?.takenDate
    }

    private struct Bucket: Decodable { var timeBucket: String, count: Int }

    /// How many photos and videos the timeline has in each month.
    private func buckets() async throws -> [Bucket] {
        try await read([Bucket].self, request("timeline/buckets", [("visibility", "timeline"), ("withPartners", "true")]))
    }

    public func libraryMark() async throws -> ServerLibraryMark {
        ServerLibraryMark(content: try await buckets().map { "\($0.timeBucket) \($0.count)" })
    }

    public func current(_ photo: ServerPhoto) async throws -> ServerPhoto {
        // 400: "Not found or no asset.read access" (4.0.1).
        try await ServerRequests.finding(goneFor: [400, 404]) { try await read(Asset.self, request("assets/\(photo.uid)")).photo }
    }

    public func personalCaption(of photo: ServerPhoto) async -> String? { Self.caption(from: photo.caption) }

    /// What cameras write by themselves in every file's description.
    private static let cameraDescriptions: Set<String> = [
        "OLYMPUS DIGITAL CAMERA", "SONY DSC", "DIGITAL CAMERA", "DCIM", "SAMSUNG CAMERA PICTURES", "SAMSUNG DIGITAL CAMERA",
        "KONICA MINOLTA DIGITAL CAMERA", "MINOLTA DIGITAL CAMERA", "KODAK DIGITAL STILL CAMERA", "CASIO COMPUTER CO.,LTD.",
        "EXIF_JPEG_PICTURE", "DIGITAL STILL CAMERA", "DEFAULT"
    ]

    /// The first line of a description, unless a camera wrote it (Immich does not say who did).
    static func caption(from description: String) -> String? {
        let line = description.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        guard let line, !cameraDescriptions.contains(line.uppercased()) else { return nil }
        return line
    }

    /// The asset's identifier in a thumbnail's `hash` (see `Asset.photo`).
    private static func asset(of hash: String) -> String { String(hash.prefix { $0 != "." }) }

    private func thumbnailRequest(_ asset: String, size: String) -> URLRequest {
        // `edited`: the photo as edited in Immich when it was, as Immich's own pages show it.
        request("assets/\(asset)/thumbnail", [("size", size), ("edited", "true")])
    }

    public func thumbnail(_ hash: String, size: ThumbnailSize) async throws -> Data {
        try await ServerRequests.data(for: thumbnailRequest(Self.asset(of: hash), size: size == .large ? "preview" : "thumbnail"), in: session).0
    }

    public func download(_ file: ServerFile, of photo: ServerPhoto) async throws -> (location: URL, name: String) {
        if file.isOriginal {
            return (try await ServerRequests.finding { try await ServerRequests.download(request("assets/\(file.hash)/original"), in: session).0 }, file.fileName)
        }
        if file.isEdited {
            // At full size, a file Immich made in the format of its settings.
            let (location, http) = try await downloadEdited(file)
            if let name = Self.renditionName(file.fileName, type: http.mimeType) { return (location, name) }
            try? FileManager.default.removeItem(at: location)
        }
        return try await downloadRendition(of: file)
    }

    /// Immich says that a photo is edited before it has made the edited file, and gives the original
    /// meanwhile without a word (seen on 4.0.1: a moment on an idle server, longer on a busy one).
    /// The original is known by its size: then the file is asked for again, for up to
    /// `editedAttempts` seconds, rather than printed without the edit.
    private func downloadEdited(_ file: ServerFile) async throws -> (URL, HTTPURLResponse) {
        for attempt in 1...Self.editedAttempts {
            let (location, http) = try await ServerRequests.finding {
                try await ServerRequests.download(request("assets/\(file.hash)/original", [("edited", "true")]), in: session)
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.intValue
            if file.originalSize == 0 || size != file.originalSize { return (location, http) }
            try? FileManager.default.removeItem(at: location)
            if attempt < Self.editedAttempts { try await Task.sleep(for: .seconds(1)) }
        }
        throw PhotoServerError.timedOut
    }

    private static let editedAttempts = 20

    /// Immich's picture of an original the app cannot read (a RAW): at full size when Immich keeps
    /// one, else (it answers with it by itself) its preview, 1440 pixels on the short side by default.
    private func downloadRendition(of file: ServerFile) async throws -> (location: URL, name: String) {
        for size in ["fullsize", "preview"] {
            let (location, http) = try await ServerRequests.download(thumbnailRequest(file.hash, size: size), in: session)
            if let name = Self.renditionName(file.fileName, type: http.mimeType) { return (location, name) }
            // "fullsize" of an original a browser can show (a GIF) is the original itself.
            try? FileManager.default.removeItem(at: location)
        }
        throw PhotoServerError.invalidResponse
    }

    /// "IMG_1.CR2" as a JPEG: "IMG_1.jpg"; nil for a type the app does not read.
    static func renditionName(_ original: String, type: String?) -> String? {
        let extensions = ["image/jpeg": "jpg", "image/webp": "webp", "image/png": "png", "image/avif": "avif", "image/jxl": "jxl",
                          "image/heic": "heic", "image/heif": "heif", "image/tiff": "tiff"]
        guard let ending = type.flatMap({ extensions[$0.lowercased()] }) else { return nil }
        return (original as NSString).deletingPathExtension + "." + ending
    }

    // MARK: Answers

    private struct Album: Decodable {
        var id: String
        var albumName: String?
        var albumThumbnailAssetId: String?
        var assetCount: Int?
        var createdAt: String?
        var updatedAt: String?
        /// The last change of one of its photos (an edit, a new description).
        var lastModifiedAssetTimestamp: String?
        /// The day of its newest photo.
        var endDate: String?

        var album: ServerAlbum {
            ServerAlbum(uid: id, title: albumName ?? "", thumb: albumThumbnailAssetId ?? "", photoCount: assetCount ?? 0,
                        updatedAt: [updatedAt, lastModifiedAssetTimestamp].compactMap { $0 }.joined(separator: " "),
                        createdAt: createdAt ?? "", newestDate: endDate.flatMap(ServerDates.parse))
        }
    }

    private struct Search: Encodable {
        var albumIds: [String]?
        var type = "IMAGE"
        var visibility: String?
        var order: String
        var page: Int
        var size: Int
        /// The description, the place and the camera.
        var withExif = true
    }

    private struct SearchAnswer: Decodable {
        struct Page: Decodable {
            var items: [Asset]
            var nextPage: String?
        }
        var assets: Page
    }

    private struct Asset: Decodable {
        struct Exif: Decodable {
            var description: String?
            var city: String?
            var state: String?
            var country: String?
            var make: String?
            var model: String?
            var fileSizeInByte: Int?
        }

        var id: String
        var originalFileName: String?
        /// The camera's clock written as UTC, as PhotoPrism's.
        var localDateTime: String?
        var width: Int?
        var height: Int?
        var thumbhash: String?
        var isFavorite: Bool?
        var isEdited: Bool?
        var updatedAt: String?
        var exifInfo: Exif?

        var photo: ServerPhoto {
            let name = originalFileName ?? "", edited = isEdited ?? false
            // Immich's own picture of the photo: what prints when it was edited there or when the
            // original is not a format the app reads (its size is not known before it is read).
            var made = ServerFile(uid: id, name: (name as NSString).deletingPathExtension + ".jpg", root: "immich", hash: id, primary: true)
            made.isEdited = edited
            made.originalSize = exifInfo?.fileSizeInByte ?? 0
            if edited { (made.width, made.height) = (width ?? 0, height ?? 0) }
            let original = ServerFile(uid: id, name: name, hash: id, primary: true, width: width ?? 0, height: height ?? 0,
                                      size: exifInfo?.fileSizeInByte ?? 0)
            // The thumbnails change with the edits: the thumbhash (made from the picture) is part
            // of what they are kept under.
            let look = (thumbhash ?? "").unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.suffix(16)
            var photo = ServerPhoto(uid: id, takenAtLocal: localDateTime ?? "", width: width ?? 0, height: height ?? 0,
                                    hash: look.isEmpty ? id : id + "." + String(String.UnicodeScalarView(look)),
                                    fileName: name, favorite: isFavorite ?? false, caption: exifInfo?.description ?? "",
                                    // A camera's photo has a date of its own, as far as anyone can tell.
                                    takenSource: exifInfo?.make == nil && exifInfo?.model == nil ? ServerPhoto.unconfirmedSource : "meta",
                                    placeCity: exifInfo?.city ?? "", placeState: exifInfo?.state ?? "", files: edited ? [made] : [original, made])
            photo.placeCountryName = exifInfo?.country ?? ""
            photo.revision = updatedAt ?? ""
            return photo
        }
    }
}
