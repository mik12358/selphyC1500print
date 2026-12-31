import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
@testable import SELPHYCP1500Print

/// A stand-in PhotoPrism for the README's screenshot of the PhotoPrism sidebar: four albums whose
/// photos are parts of the validation assistant's test pictures (free licences, see
/// Packaging/TestPhotos/CREDITS.md), so that the screenshot shows real pictures. Read only, like
/// `FakePhotoPrism`, whose answers were checked against the real server.
final class ShowcasePhotoPrism: URLProtocol {
    static let password = "showcase-app-password"
    static let address = "http://192.168.1.110:2342"
    static let lock = NSLock()

    /// One photo: a square part of a test picture (centre and side as fractions of the picture's
    /// width and height; the side is a fraction of the shorter side).
    struct Shot: Sendable {
        let uid: String
        let role: PhotoRole
        let centre: CGPoint
        let side: CGFloat
        let taken: String
        let name: String
        var hash: String { "h-\(uid)" }
    }

    struct Album: Sendable {
        let uid: String
        let title: String
        let shots: [String]
    }

    static let shots: [Shot] = [
        Shot(uid: "m1", role: .market, centre: CGPoint(x: 0.5, y: 0.55), side: 1.0, taken: "2026-12-14T10:12:00Z", name: "IMG_4120.jpg"),
        Shot(uid: "m2", role: .market, centre: CGPoint(x: 0.55, y: 0.82), side: 0.36, taken: "2026-12-14T10:14:00Z", name: "IMG_4121.jpg"),
        Shot(uid: "m3", role: .market, centre: CGPoint(x: 0.3, y: 0.5), side: 0.42, taken: "2026-12-14T10:15:00Z", name: "IMG_4122.jpg"),
        Shot(uid: "m4", role: .market, centre: CGPoint(x: 0.8, y: 0.3), side: 0.46, taken: "2026-12-14T10:19:00Z", name: "IMG_4125.jpg"),
        Shot(uid: "p1", role: .portraitLeaves, centre: CGPoint(x: 0.5, y: 0.55), side: 1.0, taken: "2026-10-03T16:40:00Z", name: "DSC_0871.jpg"),
        Shot(uid: "p2", role: .portraitLeaves, centre: CGPoint(x: 0.58, y: 0.6), side: 0.5, taken: "2026-10-03T16:41:00Z", name: "DSC_0872.jpg"),
        Shot(uid: "p3", role: .portraitLeaves, centre: CGPoint(x: 0.3, y: 0.18), side: 0.45, taken: "2026-10-03T16:44:00Z", name: "DSC_0875.jpg"),
        Shot(uid: "f2", role: .portraitFlowers, centre: CGPoint(x: 0.5, y: 0.45), side: 0.6, taken: "2026-10-03T17:02:00Z", name: "DSC_0880.jpg"),
        Shot(uid: "l1", role: .landscape, centre: CGPoint(x: 0.5, y: 0.5), side: 1.0, taken: "2026-08-16T18:30:00Z", name: "IMG_2210.jpg"),
        Shot(uid: "l2", role: .landscape, centre: CGPoint(x: 0.3, y: 0.72), side: 0.45, taken: "2026-08-16T18:32:00Z", name: "IMG_2211.jpg"),
        Shot(uid: "l3", role: .landscape, centre: CGPoint(x: 0.62, y: 0.32), side: 0.6, taken: "2026-08-16T18:35:00Z", name: "IMG_2214.jpg"),
        Shot(uid: "l4", role: .landscape, centre: CGPoint(x: 0.35, y: 0.84), side: 0.3, taken: "2026-08-16T18:36:00Z", name: "IMG_2215.jpg"),
        Shot(uid: "f1", role: .portraitFlowers, centre: CGPoint(x: 0.5, y: 0.5), side: 1.0, taken: "2026-06-20T11:05:00Z", name: "IMG_1702.jpg"),
        Shot(uid: "f3", role: .portraitFlowers, centre: CGPoint(x: 0.5, y: 0.25), side: 0.36, taken: "2026-06-20T11:06:00Z", name: "IMG_1703.jpg")
    ]

    static let albums: [Album] = [
        Album(uid: "a-market", title: "261214 - Mercatino", shots: ["m1", "m2", "m3", "m4"]),
        Album(uid: "a-garden", title: "261003 - Giardino", shots: ["p1", "p2", "p3", "f2"]),
        Album(uid: "a-tuscany", title: "260816 - Val d'Orcia", shots: ["l1", "l2", "l3", "l4"]),
        Album(uid: "a-summer", title: "260620 - Estate", shots: ["f1", "f3"])
    ]

    /// The photos the screenshot shows marked.
    static let marked = ["m1", "p2", "l1"]

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ShowcasePhotoPrism.self]
        return URLSession(configuration: configuration)
    }

    nonisolated(unsafe) private static var pictures: [PhotoRole: CGImage] = [:]
    nonisolated(unsafe) private static var rendered: [String: Data] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, body, headers) = Self.lock.withLock { Self.answer(request) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func json(_ object: Any, _ headers: [String: String] = [:]) -> (Int, Data, [String: String]) {
        (200, try! JSONSerialization.data(withJSONObject: object), headers)
    }

    private static func photo(_ shot: Shot) -> [String: Any] {
        let path = "2026/\(shot.name)"
        return ["UID": shot.uid, "Title": "", "TakenAtLocal": shot.taken, "CreatedAt": shot.taken, "Width": 6000, "Height": 4000,
                "Hash": shot.hash, "FileName": path, "Type": "image",
                "Files": [["Name": path, "Root": "/", "Hash": shot.hash, "MediaType": "image", "Primary": true, "Width": 6000, "Height": 4000]]]
    }

    private static func answer(_ request: URLRequest) -> (Int, Data, [String: String]) {
        let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
        let query = Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let authorised = request.value(forHTTPHeaderField: "Authorization") == "Bearer \(password)"
        let path = components.path
        if path == "/api/v1/status" { return json(["status": "operational"]) }
        if path == "/api/v1/config" {
            return authorised ? json(["version": "261029", "previewToken": "prev", "downloadToken": "down",
                                      "count": ["photos": shots.count, "albums": albums.count]]) : json(["version": "261029"])
        }
        if path.hasPrefix("/api/v1/t/") {
            // /api/v1/t/{hash}/{token}/{size}
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count >= 6, parts[4] == "prev", let shot = shots.first(where: { $0.hash == parts[3] }),
                  let data = thumbnail(shot, square: parts[5].hasPrefix("tile_")) else { return (404, Data(), [:]) }
            return (200, data, ["Content-Type": "image/jpeg"])
        }
        guard authorised else { return (401, Data(#"{"error":"Please log in to your account"}"#.utf8), [:]) }
        if path == "/api/v1/albums" {
            let offset = Int(query["offset"] ?? "0") ?? 0
            let list: [[String: Any]] = albums.map { album in
                ["UID": album.uid, "Title": album.title, "Thumb": "h-\(album.shots[0])", "PhotoCount": album.shots.count,
                 "UpdatedAt": "2026-12-18T19:03:27Z", "Year": 0]
            }
            return json(offset == 0 ? list : [], ["X-Count": String(offset == 0 ? list.count : 0)])
        }
        if path == "/api/v1/photos" {
            var chosen = query["s"].map { uid in albums.first { $0.uid == uid }?.shots ?? [] } ?? shots.map(\.uid)
            let taken = { (uid: String) in shots.first { $0.uid == uid }?.taken ?? "" }
            switch query["order"] {
            case "newest", "added": chosen.sort { taken($0) > taken($1) }
            default: chosen.sort { taken($0) < taken($1) }
            }
            let offset = Int(query["offset"] ?? "0") ?? 0, count = Int(query["count"] ?? "100") ?? 100
            let page = Array(chosen.dropFirst(offset).prefix(count))
            return json(page.compactMap { uid in shots.first { $0.uid == uid }.map(photo) }, ["X-Count": String(page.count)])
        }
        return (404, Data(), [:])
    }

    /// The part of the test picture a photo shows, as a JPEG: square for the tiles, 3:2 otherwise.
    fileprivate static func thumbnail(_ shot: Shot, square: Bool) -> Data? {
        let key = "\(shot.uid)-\(square)"
        if let data = rendered[key] { return data }
        if pictures[shot.role] == nil, let url = BuiltInTestPhotos.url(for: shot.role),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            pictures[shot.role] = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let picture = pictures[shot.role] else { return nil }
        let w = CGFloat(picture.width), h = CGFloat(picture.height)
        let side = min(w, h) * shot.side
        let cropWidth = square ? side : min(w, side * 1.5), cropHeight = square ? side : cropWidth / 1.5
        let x = min(max(0, shot.centre.x * w - cropWidth / 2), w - cropWidth)
        let y = min(max(0, shot.centre.y * h - cropHeight / 2), h - cropHeight)
        guard let crop = picture.cropping(to: CGRect(x: x, y: y, width: cropWidth, height: cropHeight).integral) else { return nil }
        let outWidth = square ? 500 : 720, outHeight = square ? 500 : 480
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: outWidth, height: outHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        rendered[key] = data as Data
        return data as Data
    }
}

/// A stand-in Immich for the README's screenshot of the Immich sidebar: the photos of
/// `ShowcasePhotoPrism` in albums of its own, one of them edited in Immich. Read only, like
/// `FakeImmich`, whose answers were checked against the real server.
final class ShowcaseImmich: URLProtocol {
    static let key = "showcase-key"
    static let address = "http://192.168.1.20:2283"
    static let edited = "l3"
    /// The photos the screenshot shows marked.
    static let marked = ["f1", "l3"]

    static let albums: [ShowcasePhotoPrism.Album] = [
        .init(uid: "i-market", title: "Farmers' market", shots: ["m1", "m2", "m3", "m4"]),
        .init(uid: "i-garden", title: "In the garden", shots: ["p1", "p2", "p3", "f2"]),
        .init(uid: "i-tuscany", title: "Summer in Tuscany", shots: ["l1", "l2", "l3", "l4"]),
        .init(uid: "i-party", title: "Birthday party", shots: ["f1", "f3"])
    ]

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ShowcaseImmich.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        // The pictures are made and kept by ShowcasePhotoPrism, under its lock.
        let (status, body, type) = ShowcasePhotoPrism.lock.withLock { Self.answer(request) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func json(_ object: Any, status: Int = 200) -> (Int, Data, String) {
        (status, try! JSONSerialization.data(withJSONObject: object), "application/json")
    }

    private static func taken(_ uid: String) -> String { ShowcasePhotoPrism.shots.first { $0.uid == uid }?.taken ?? "" }

    private static func asset(_ shot: ShowcasePhotoPrism.Shot) -> [String: Any] {
        ["id": shot.uid, "originalFileName": shot.name, "localDateTime": shot.taken, "width": 6000, "height": 4000,
         "isEdited": shot.uid == edited, "thumbhash": "", "type": "IMAGE", "isFavorite": false, "visibility": "timeline",
         "updatedAt": shot.taken, "exifInfo": ["description": "", "fileSizeInByte": 8_000_000, "make": "Canon"] as [String: Any]]
    }

    private static func answer(_ request: URLRequest) -> (Int, Data, String) {
        let path = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.path
        if path == "/api/server/ping" { return json(["res": "pong"]) }
        if path == "/api/server/version" { return json(["major": 4, "minor": 0, "patch": 1]) }
        guard request.value(forHTTPHeaderField: "x-api-key") == key else { return json(["message": "Invalid API key"], status: 401) }
        let shots = ShowcasePhotoPrism.shots
        switch path {
        case "/api/albums":
            return json(albums.map { album in
                ["id": album.uid, "albumName": album.title, "albumThumbnailAssetId": album.shots[0], "assetCount": album.shots.count,
                 "endDate": album.shots.map(taken).max() ?? "", "updatedAt": "2026-12-18T19:03:27.000Z"] as [String: Any]
            })
        case "/api/timeline/buckets":
            let months = Dictionary(grouping: shots) { String($0.taken.prefix(7)) }
            return json(months.sorted { $0.key > $1.key }.map { ["timeBucket": $0.key + "-01", "count": $0.value.count] as [String: Any] })
        case "/api/search/metadata":
            let search = FakeImmich.body(of: request)
            var found = shots
            if let album = (search["albumIds"] as? [String])?.first {
                let uids = albums.first { $0.uid == album }?.shots ?? []
                found = shots.filter { uids.contains($0.uid) }
            }
            let oldest = search["order"] as? String == "asc"
            found.sort { oldest ? $0.taken < $1.taken : $0.taken > $1.taken }
            return json(["assets": ["count": found.count, "items": found.map(asset), "nextPage": NSNull()] as [String: Any]])
        default:
            let parts = path.split(separator: "/").map(String.init)      // api, assets, id, thumbnail
            guard parts.count == 4, parts[1] == "assets", parts[3] == "thumbnail", let shot = shots.first(where: { $0.uid == parts[2] }),
                  let data = ShowcasePhotoPrism.thumbnail(shot, square: false) else { return json(["message": "Not found"], status: 404) }
            return (200, data, "image/jpeg")
        }
    }
}

/// The README's picture of the frames: every frame drawn by the app's own renderer on one of the
/// test pictures, one sheet each, written as JPEG (the gallery is put together from them).
enum ReadmeFrames {
    static func render(to folder: URL) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let days: [PhotoRole: DateComponents] = [
            .landscape: DateComponents(year: 2026, month: 8, day: 16), .portraitFlowers: DateComponents(year: 2026, month: 6, day: 20),
            .market: DateComponents(year: 2026, month: 12, day: 14), .portraitLeaves: DateComponents(year: 2026, month: 10, day: 3)
        ]
        let roles: [PhotoRole] = [.landscape, .portraitFlowers, .market, .portraitLeaves]
        var bitmaps: [PhotoRole: PrintRaster.Bitmap] = [:]
        for role in roles {
            guard let url = BuiltInTestPhotos.url(for: role), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            bitmaps[role] = try PrintRaster.bitmap(from: image)
        }
        let captions: [PhotoRole: (String, String)] = [
            .landscape: ("Val d'Orcia", "Pienza"), .portraitFlowers: ("Summer party", "Firenze"),
            .market: ("Christmas market", "Bolzano"), .portraitLeaves: ("In the garden", "Lucca")
        ]
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        for (index, style) in SheetStyle.allCases.enumerated() where style != .plain {
            for role in roles {
                guard let bitmap = bitmaps[role] else { continue }
                var decoration = SheetDecoration()
                decoration.style = style
                decoration.texts = [SheetTexts(caption: captions[role]?.0 ?? "", date: days[role].flatMap(calendar.date(from:)),
                                               place: captions[role]?.1 ?? "")]
                decoration.calendarYear = 2026
                decoration.calendarMonth = 8
                decoration.greetingYear = 2026
                decoration.language = .english
                let sheet = try PrintRaster.renderDecorated(places: [bitmap], layout: .one, area: area, fit: .fit, decoration: decoration)
                let image = try PrintRaster.image(from: sheet)
                let url = folder.appendingPathComponent(String(format: "readme-frame-%02d-%@-%@.jpg", index, style.rawValue, role.rawValue))
                guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
                CGImageDestinationFinalize(destination)
            }
        }
    }
}

/// The pictures of the photo adjustments and of the test sheet (2.3) for the README, the guide and the site.
@MainActor
enum ReadmeAdjustments {
    /// Moderate values, as the texts beside the pictures say. scripts/make-site-images.py uses the same.
    static let example = PhotoAdjustments([.exposure: 3, .shadows: 30, .temperature: 15])

    static func render(to folder: URL, landscape: URL, settings: AppSettings,
                       snapshot: (String, AnyView, CGSize, TimeInterval) throws -> Void) throws {
        guard let printerICC = try settings.readProfile() else { return }
        defer { PhotoEdits.shared.clearAll() }
        let queue = PrintQueueModel(store: PrintRecordStore(folder: folder.appendingPathComponent("records", isDirectory: true)))
        defer { try? FileManager.default.removeItem(at: folder.appendingPathComponent("records", isDirectory: true)) }
        PhotoEdits.shared.set(example, for: landscape)
        try snapshot("readme-8-adjustments", AnyView(MainInspector(analysis: PreviewAnalysis(), openSettings: {}, photo: landscape, photos: [landscape])
            .themed(.neutralGrey).environment(settings).environment(queue)), CGSize(width: 280, height: 660), 2)
        PhotoEdits.shared.clearAll()
        for (role, kind) in [(PhotoRole.landscape, TestSheet.Kind.light), (.portraitFlowers, .both), (.portraitLeaves, .both)] {
            guard let photo = BuiltInTestPhotos.url(for: role) else { continue }
            let name = "\(role.rawValue)-\(kind.rawValue)"
            try snapshot("readme-9-test-sheet-window-\(name)", AnyView(TestSheetView(photo: photo, adjustments: .none, queue: queue, kind: kind) { _ in }
                .environment(settings)), CGSize(width: 580, height: 640), 15)
            // The sheet itself, as the app makes it, in the colours it is expected to print with.
            let versions = TestSheet.versions(kind, around: .none)
            let (sheet, across) = try TestSheet.make(photo: photo, versions: versions, labels: versions.map { TestSheet.label($0, kind) },
                                                     printerICC: printerICC, intent: .perceptual, blackPointCompensation: true)
            let picture = try TestSheet.preview(sheet, across: across, printerICC: printerICC, display: nil)
            let url = folder.appendingPathComponent("readme-9-test-sheet-\(name).jpg")
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, picture, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
            CGImageDestinationFinalize(destination)
        }
    }
}
