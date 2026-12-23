import Foundation

/// What the app reads from a photo server, only the fields it uses. The JSON is PhotoPrism's (REST
/// API /api/v1); `ImmichClient` makes the same values from Immich's answers.
/// Every field is optional in the JSON: a server that leaves one out still decodes.

/// An album (for PhotoPrism manual albums only: type "album").
public struct ServerAlbum: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var uid: String
    public var title: String
    /// The hash of the cover photo's file: its thumbnail is the cover (empty: an empty album).
    public var thumb: String
    public var photoCount: Int
    /// Changes when photos are added or removed: the date of the album is read again then.
    public var updatedAt: String
    public var createdAt: String
    /// When its newest photo was taken, when the server says it with the album (Immich; PhotoPrism
    /// does not, so the app reads it: see `ServerCatalogue`).
    public var newestDate: Date?

    public var id: String { uid }

    public init(uid: String, title: String, thumb: String = "", photoCount: Int = 0, updatedAt: String = "", createdAt: String = "",
                newestDate: Date? = nil) {
        self.uid = uid
        self.title = title
        self.thumb = thumb
        self.photoCount = photoCount
        self.updatedAt = updatedAt
        self.createdAt = createdAt
        self.newestDate = newestDate
    }

    enum CodingKeys: String, CodingKey {
        case uid = "UID", title = "Title", thumb = "Thumb", photoCount = "PhotoCount", updatedAt = "UpdatedAt", createdAt = "CreatedAt"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decode(String.self, forKey: .uid)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        thumb = try c.decodeIfPresent(String.self, forKey: .thumb) ?? ""
        photoCount = try c.decodeIfPresent(Int.self, forKey: .photoCount) ?? 0
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }
}

/// One file of a photo: the original, a JPEG the server made of it, a video...
public struct ServerFile: Codable, Equatable, Hashable, Sendable {
    public var uid: String
    /// The path under its root, e.g. "2025/trip/img01.jpg".
    public var name: String
    /// "/" for the originals folder, "sidecar" for files PhotoPrism made (a JPEG of a HEIC or RAW),
    /// "immich" for a picture Immich made.
    public var root: String
    public var hash: String
    public var fileType: String
    public var mediaType: String
    public var primary: Bool
    public var width: Int
    public var height: Int
    public var size: Int
    /// The photo as edited on the server (Immich: cropped, rotated, mirrored), not its original.
    public var isEdited = false
    /// The size of the original an edited photo was made from, in bytes (0: not known).
    public var originalSize = 0

    public init(uid: String = "", name: String, root: String = "/", hash: String, fileType: String = "",
                mediaType: String = "image", primary: Bool = false, width: Int = 0, height: Int = 0, size: Int = 0) {
        self.uid = uid
        self.name = name
        self.root = root
        self.hash = hash
        self.fileType = fileType
        self.mediaType = mediaType
        self.primary = primary
        self.width = width
        self.height = height
        self.size = size
    }

    enum CodingKeys: String, CodingKey {
        case uid = "UID", name = "Name", root = "Root", hash = "Hash", fileType = "FileType", mediaType = "MediaType"
        case primary = "Primary", width = "Width", height = "Height", size = "Size"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decodeIfPresent(String.self, forKey: .uid) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        root = try c.decodeIfPresent(String.self, forKey: .root) ?? ""
        hash = try c.decodeIfPresent(String.self, forKey: .hash) ?? ""
        fileType = try c.decodeIfPresent(String.self, forKey: .fileType) ?? ""
        mediaType = try c.decodeIfPresent(String.self, forKey: .mediaType) ?? ""
        primary = try c.decodeIfPresent(Bool.self, forKey: .primary) ?? false
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
    }

    /// The file's name without its folders.
    public var fileName: String { (name as NSString).lastPathComponent }

    /// Its extension, lower case.
    public var fileExtension: String { (name as NSString).pathExtension.lowercased() }

    /// In the originals folder (not a file the server made).
    public var isOriginal: Bool { root == "/" || root.isEmpty }

    public var isImage: Bool { mediaType.isEmpty || mediaType == "image" || mediaType == "raw" }
}

/// A photo of the library.
public struct ServerPhoto: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var uid: String
    public var title: String
    /// When it was taken, in the local time of the place (PhotoPrism writes it with a "Z", but it
    /// is the clock of the camera): shown as it is, never converted to another time zone.
    public var takenAtLocal: String {
        didSet { takenDate = ServerDates.parse(takenAtLocal) }
    }
    /// The moment it was taken (the camera's clock, read as UTC so that it is never shifted), or
    /// nil when unknown. Parsed once: thousands of photos are sorted and grouped by it.
    public private(set) var takenDate: Date?
    public var width: Int
    public var height: Int
    /// The hash of the primary file: its thumbnails.
    public var hash: String
    public var fileName: String
    /// "image", "raw", "live", "video", "animated"...
    public var type: String
    public var isPrivate: Bool
    public var favorite: Bool
    public var caption: String
    public var placeLabel: String
    /// Where the date comes from: "meta" (the file), "manual" (typed in PhotoPrism), "name",
    /// "xmp", "batch", "estimate" (guessed) or "" (unknown); `unconfirmedSource` for Immich.
    public var takenSource: String
    /// The place where it was taken ("Unknown" and "zz" when PhotoPrism does not know it).
    public var placeCity: String
    public var placeState: String
    /// A two-letter country code ("it"), "zz" when unknown.
    public var placeCountry: String
    /// The country's name, when the server gives that and not its code (Immich, in English).
    public var placeCountryName = ""
    public var files: [ServerFile]
    /// Changes whenever the photo does on the server (Immich, whose photos can be edited; empty
    /// for PhotoPrism, whose files' hashes tell).
    public var revision = ""

    public var id: String { uid }

    public init(uid: String, title: String = "", takenAtLocal: String = "", width: Int = 0, height: Int = 0, hash: String = "",
                fileName: String = "", type: String = "image", isPrivate: Bool = false, favorite: Bool = false,
                caption: String = "", placeLabel: String = "", takenSource: String = "", placeCity: String = "",
                placeState: String = "", placeCountry: String = "", files: [ServerFile] = []) {
        self.uid = uid
        self.title = title
        self.takenAtLocal = takenAtLocal
        self.takenDate = ServerDates.parse(takenAtLocal)
        self.width = width
        self.height = height
        self.hash = hash
        self.fileName = fileName
        self.type = type
        self.isPrivate = isPrivate
        self.favorite = favorite
        self.caption = caption
        self.placeLabel = placeLabel
        self.takenSource = takenSource
        self.placeCity = placeCity
        self.placeState = placeState
        self.placeCountry = placeCountry
        self.files = files
    }

    enum CodingKeys: String, CodingKey {
        case uid = "UID", title = "Title", takenAtLocal = "TakenAtLocal", takenAt = "TakenAt", width = "Width", height = "Height"
        case hash = "Hash", fileName = "FileName", type = "Type", isPrivate = "Private", favorite = "Favorite"
        case caption = "Caption", placeLabel = "PlaceLabel", files = "Files"
        case takenSource = "TakenSrc", placeCity = "PlaceCity", placeState = "PlaceState", placeCountry = "PlaceCountry"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decode(String.self, forKey: .uid)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        let local = try c.decodeIfPresent(String.self, forKey: .takenAtLocal) ?? ""
        takenAtLocal = local.isEmpty ? (try c.decodeIfPresent(String.self, forKey: .takenAt) ?? "") : local
        takenDate = ServerDates.parse(takenAtLocal)
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        hash = try c.decodeIfPresent(String.self, forKey: .hash) ?? ""
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "image"
        isPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        placeLabel = try c.decodeIfPresent(String.self, forKey: .placeLabel) ?? ""
        takenSource = try c.decodeIfPresent(String.self, forKey: .takenSource) ?? ""
        placeCity = try c.decodeIfPresent(String.self, forKey: .placeCity) ?? ""
        placeState = try c.decodeIfPresent(String.self, forKey: .placeState) ?? ""
        placeCountry = try c.decodeIfPresent(String.self, forKey: .placeCountry) ?? ""
        files = try c.decodeIfPresent([ServerFile].self, forKey: .files) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(uid, forKey: .uid)
        try c.encode(title, forKey: .title)
        try c.encode(takenAtLocal, forKey: .takenAtLocal)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(hash, forKey: .hash)
        try c.encode(fileName, forKey: .fileName)
        try c.encode(type, forKey: .type)
        try c.encode(isPrivate, forKey: .isPrivate)
        try c.encode(favorite, forKey: .favorite)
        try c.encode(caption, forKey: .caption)
        try c.encode(placeLabel, forKey: .placeLabel)
        try c.encode(takenSource, forKey: .takenSource)
        try c.encode(placeCity, forKey: .placeCity)
        try c.encode(placeState, forKey: .placeState)
        try c.encode(placeCountry, forKey: .placeCountry)
        try c.encode(files, forKey: .files)
    }

    /// The place for a postmark: the town, else the region (nil: PhotoPrism does not know it;
    /// the country, a code, is named by the app in its language: `placeCountryCode`).
    public var postmarkPlace: String? {
        for value in [placeCity, placeState] {
            let text = value.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, text != "Unknown" { return text }
        }
        return nil
    }

    /// The country's code when it is known ("it"), else nil.
    public var placeCountryCode: String? {
        let code = placeCountry.trimmingCharacters(in: .whitespaces)
        return code.count == 2 && code != "zz" ? code : nil
    }

    /// Immich gives every photo a date and does not say when it is only the file's.
    public static let unconfirmedSource = "unconfirmed"

    /// The server's date of a photo that may be only the date of its file: to be trusted when the
    /// photo itself has a date (this one may have been corrected on the server).
    public var unconfirmedTakenDate: Date? { takenSource == Self.unconfirmedSource ? takenDate : nil }

    /// The date it was taken when PhotoPrism knows it (from the file, typed in PhotoPrism, from
    /// the file name or a sidecar), not when it is guessed ("estimate") or unknown.
    public var knownTakenDate: Date? {
        ["meta", "manual", "xmp", "name", "batch"].contains(takenSource) ? takenDate : nil
    }

    /// A video only (nothing to print).
    public var isVideo: Bool { type == "video" }

    /// The file to print. The original when the app can read it (JPEG, HEIC, JPEG XL, PNG, TIFF...:
    /// `readable`, lower-case extensions), so that its full resolution and colour profile are
    /// kept; for a RAW original (or another format the app cannot read) the JPEG that the server
    /// made of it, and so for a photo edited in Immich. nil: no image file the app can read.
    public func printFile(readable: Set<String>) -> ServerFile? {
        let images = files.filter { $0.isImage && !$0.hash.isEmpty && readable.contains($0.fileExtension) }
        let originals = images.filter(\.isOriginal)
        if let original = originals.first(where: \.primary) ?? originals.max(by: { $0.width * $0.height < $1.width * $1.height }) {
            return original
        }
        return images.first(where: \.primary) ?? images.max(by: { $0.width * $0.height < $1.width * $1.height })
    }
}

/// What only a photo's own page (/photos/{uid}) tells: where its title and caption come from.
public struct PhotoPrismPhotoDetails: Decodable, Equatable, Sendable {
    public var title: String
    /// "" (made by PhotoPrism from the place, labels or file name), "manual" (typed in
    /// PhotoPrism), "meta" (the file's description), "xmp", "batch"...
    public var titleSource: String
    public var caption: String
    public var captionSource: String

    public init(title: String = "", titleSource: String = "", caption: String = "", captionSource: String = "") {
        self.title = title
        self.titleSource = titleSource
        self.caption = caption
        self.captionSource = captionSource
    }

    enum CodingKeys: String, CodingKey {
        case title = "Title", titleSource = "TitleSrc", caption = "Caption", captionSource = "CaptionSrc"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleSource = try c.decodeIfPresent(String.self, forKey: .titleSource) ?? ""
        caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        captionSource = try c.decodeIfPresent(String.self, forKey: .captionSource) ?? ""
    }

    /// Sources written by a person: typed in PhotoPrism, edited for many photos, or in a sidecar.
    /// A title PhotoPrism made itself ("Sunset / Rome / 2025") or a camera's description ("OLYMPUS
    /// DIGITAL CAMERA") is not a caption.
    static let personal: Set<String> = ["manual", "batch", "xmp"]

    /// The caption for a frame: the title written by a person, else the caption written by a
    /// person (first line); nil when there is none.
    public var personalCaption: String? {
        let candidates = [(title, titleSource), (caption, captionSource)]
        for (text, source) in candidates where Self.personal.contains(source) {
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            if !line.isEmpty { return line }
        }
        return nil
    }
}

/// The server's settings the app needs, from /api/v1/config.
public struct PhotoPrismConfig: Codable, Equatable, Sendable {
    public var version: String
    /// In the thumbnail URLs.
    public var previewToken: String
    /// In the download URLs of the originals.
    public var downloadToken: String
    /// How many photos, files, albums... the library holds ("photos", "files", "archived"...):
    /// part of what tells that photos were added or removed.
    public var counts: [String: Int]

    public init(version: String = "", previewToken: String, downloadToken: String, counts: [String: Int] = [:]) {
        self.version = version
        self.previewToken = previewToken
        self.downloadToken = downloadToken
        self.counts = counts
    }

    enum CodingKeys: String, CodingKey {
        case version, previewToken, downloadToken, counts = "count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        previewToken = try c.decodeIfPresent(String.self, forKey: .previewToken) ?? ""
        downloadToken = try c.decodeIfPresent(String.self, forKey: .downloadToken) ?? ""
        counts = (try? c.decodeIfPresent([String: Int].self, forKey: .counts)) ?? [:]
    }
}

/// The servers' dates ("2025-07-04T12:00:00Z", sometimes with fractions of a second).
public enum ServerDates {
    /// "2025-07-04T12:00:00Z", with or without fractions of a second, "Z" or an offset (+02:00).
    /// Read by hand: a formatter per photo was slow with thousands of photos. "0001-..." is
    /// PhotoPrism's empty date.
    public static func parse(_ text: String) -> Date? {
        let b = Array(text.utf8)
        guard b.count >= 19, b[4] == 45, b[7] == 45, b[10] == 84 || b[10] == 32, b[13] == 58, b[16] == 58 else { return nil }
        func number(_ from: Int, _ count: Int) -> Int? {
            var value = 0
            for i in from..<(from + count) {
                let d = Int(b[i]) - 48
                guard (0...9).contains(d) else { return nil }
                value = value * 10 + d
            }
            return value
        }
        guard let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
              let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
              year > 1, (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61 else { return nil }
        var i = 19
        var fraction = 0.0
        if i < b.count, b[i] == 46 {           // "."
            i += 1
            var scale = 0.1
            while i < b.count, (48...57).contains(b[i]) {
                fraction += Double(Int(b[i]) - 48) * scale
                scale /= 10
                i += 1
            }
        }
        var offset = 0
        if i < b.count, b[i] == 43 || b[i] == 45, b.count >= i + 6, let h = number(i + 1, 2), let m = number(i + 4, 2) {
            offset = (b[i] == 43 ? 1 : -1) * (h * 3600 + m * 60)
        }
        // Days from 1970-01-01 to the civil date (Howard Hinnant's algorithm).
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        let seconds = Double(days * 86400 + hour * 3600 + minute * 60 + second - offset) + fraction
        return Date(timeIntervalSince1970: seconds)
    }

    /// The calendar the camera's local times are read in: UTC, so that no time zone moves them.
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// The day a local time falls on (for grouping the photos by day).
    public static func day(of date: Date) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: date)
    }
}
