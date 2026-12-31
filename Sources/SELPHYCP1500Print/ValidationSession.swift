import AppKit
import Foundation
import Observation

/// Security-scoped bookmarks of files and folders the user chose (the app is sandboxed).
enum Bookmarks {
    static func make(_ url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// How the bookmarks read while the app starts are resolved (the print records folder, the
    /// AirDrop folder, the files of the validation session): on the main thread, before the window
    /// opens. Never show a dialog and never try to mount a disconnected disk or network share,
    /// which can take minutes and leaves the Dock icon bouncing with no window. An item on a volume
    /// that is not mounted now is treated like a disk that is not connected.
    static let launchResolution: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI, .withoutMounting]

    static func resolve(_ data: Data?) -> URL? {
        guard let data else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    /// A fresh bookmark when `data` is stale (the item was moved or renamed since it was chosen:
    /// the system still finds it, but may stop doing so), nil when it is current or unresolvable.
    static func renewed(_ data: Data) -> Data? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: launchResolution, relativeTo: nil,
                                 bookmarkDataIsStale: &stale), stale else { return nil }
        return url.withSecurityScope { try? make($0) }
    }

    /// Runs `body` with access to the bookmarked file.
    static func withAccess<T>(_ data: Data?, _ body: (URL) throws -> T) throws -> T? {
        guard let url = resolve(data) else { return nil }
        return try url.withSecurityScope(body)
    }
}

/// The five photographs of the physical test.
enum PhotoRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case portraitLeaves = "portrait-leaves", portraitFlowers = "portrait-flowers", landscape, market, pattern
    /// The roles of 0.0.11 and earlier (synthetic pictures): no longer offered, kept only so that a
    /// session saved with them can still be read, and finished if its files were already printed.
    case portrait, foliageSky = "foliage-sky", lowKey = "low-key", blackAndWhite = "black-and-white"

    /// The roles of a new session, in the order the assistant shows them.
    static let allCases: [PhotoRole] = [.portraitLeaves, .portraitFlowers, .landscape, .market, .pattern]
    /// Every role a saved session may hold.
    static let known: [PhotoRole] = allCases + [.portrait, .foliageSky, .lowKey, .blackAndWhite]

    var isRetired: Bool { !Self.allCases.contains(self) }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .portraitLeaves: tr("Portrait among leaves (light skin, greens)")
        case .portraitFlowers: tr("Portrait with flowers (deep skin, saturated reds)")
        case .landscape: tr("Landscape (sky, clouds, wheat)")
        case .market: tr("Market (reds and oranges beyond the printer)")
        case .pattern: tr("Pattern (ramps, greys, ColorChecker)")
        case .portrait: tr("Portrait (skin tones)")
        case .foliageSky: tr("Foliage and sky")
        case .lowKey: tr("Low-key (dark tones)")
        case .blackAndWhite: tr("Black and white")
        }
    }
}

/// One sheet of the print session, known to the printer operator only by its code.
struct PlanItem: Codable, Equatable, Identifiable, Sendable {
    enum Content: Codable, Equatable, Sendable {
        case chart(ChartVariant)
        /// One photograph on one sheet, original and corrected Perceptual side by side (see
        /// `PairSheet`); `correctedFirst`: the corrected copy is the top or left half.
        case photoPair(PhotoRole, correctedFirst: Bool)
        /// One version of a photograph on a sheet of its own: the plans of 0.0.11 and earlier,
        /// kept so that a session printed with them can be finished.
        case photo(PhotoRole, corrected: Bool)

        var photoRole: PhotoRole? {
            switch self {
            case .chart: nil
            case .photoPair(let role, _), .photo(let role, _): role
            }
        }
    }

    var code: String
    var content: Content
    var id: String { code }

    var imageOptimizeOn: Bool {
        if case .chart(let variant) = content { return variant.imageOptimizeOn }
        return false
    }

    /// The variant label of the key (run-plan.csv of make_run_plan.py).
    var variantLabel: String {
        switch content {
        case .chart(let variant): variant.rawValue
        case .photoPair(let role, let correctedFirst): "\(role.rawValue)/\(correctedFirst ? "V1-V0" : "V0-V1")"
        case .photo(let role, let corrected): "\(role.rawValue)/\(corrected ? "V1" : "V0")"
        }
    }

    var keyDescription: String {
        switch content {
        case .chart(let variant):
            switch variant {
            case .v0: "chart, original file"
            case .v1: "chart, corrected Perceptual (BPC off in the app; it is forced on for v4 profiles anyway)"
            case .v2: "chart, corrected Relative colorimetric, BPC off"
            case .v3: "chart, corrected Perceptual"
            case .v4: "chart, original file"
            }
        case .photoPair(let role, let correctedFirst):
            "photo \(role.rawValue), top or left half: \(correctedFirst ? "corrected Perceptual" : "original file"), "
                + "bottom or right half: \(correctedFirst ? "original file" : "corrected Perceptual")"
        case .photo(let role, let corrected): "photo \(role.rawValue), \(corrected ? "corrected Perceptual" : "original file")"
        }
    }

    var chartVariant: ChartVariant? {
        if case .chart(let variant) = content { return variant }
        return nil
    }
}

/// A new folder name in `folder`: "name", else "name 2", "name 3", ...
func uniqueFolder(in folder: URL, name: String) -> URL {
    var candidate = folder.appendingPathComponent(name, isDirectory: true)
    var counter = 2
    while FileManager.default.fileExists(atPath: candidate.path) {
        candidate = folder.appendingPathComponent("\(name) \(counter)", isDirectory: true)
        counter += 1
    }
    return candidate
}

enum ValidationPlan {
    /// The sheets of the session in random order with blind codes P01, P02, ...: the chart
    /// variants, and one sheet per photograph with the original and the corrected copy in halves
    /// drawn at random.
    static func make(mode: ValidationMode, photos: [PhotoRole], seed: UInt64? = nil) -> [PlanItem] {
        let variants: [ChartVariant] = mode == .scanner ? ChartVariant.allCases : [.v0, .v1]
        var contents: [PlanItem.Content] = variants.map { .chart($0) }
        if let seed {
            var generator = SeededGenerator(seed: seed)
            for role in photos { contents.append(.photoPair(role, correctedFirst: Bool.random(using: &generator))) }
            contents.shuffle(using: &generator)
        } else {
            for role in photos { contents.append(.photoPair(role, correctedFirst: Bool.random())) }
            contents.shuffle()
        }
        return contents.enumerated().map { PlanItem(code: String(format: "P%02d", $0.offset + 1), content: $0.element) }
    }

    /// run-plan.csv with the key (make_run_plan.py format): keep it apart until the scans are done.
    static func keyCSV(_ plan: [PlanItem]) -> String {
        (["print_order_code,variant,content,printer_image_optimize"] + plan.map {
            "\($0.code),\($0.variantLabel),\"\($0.keyDescription)\",\($0.imageOptimizeOn ? "ON" : "OFF")"
        }).joined(separator: "\n") + "\n"
    }

    /// The sheet list for the print session: codes and the printer setting only, no content.
    static func printOrderCSV(_ plan: [PlanItem]) -> String {
        (["print_order_code,printer_image_optimize"] + plan.map { "\($0.code),\($0.imageOptimizeOn ? "ON" : "OFF")" })
            .joined(separator: "\n") + "\n"
    }
}

/// SplitMix64: a reproducible plan for the tests.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

enum ValidationMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case scanner, visual
    var id: String { rawValue }

    var title: String {
        switch self {
        case .scanner: tr("With a scanner (measured)")
        case .visual: tr("Without a scanner (visual comparison)")
        }
    }
}

struct PhotoSlot: Codable, Equatable, Sendable {
    var role: PhotoRole
    var name: String
    /// Empty for a built-in picture.
    var bookmark: Data
    /// One of the test pictures that come with the app (no bookmark needed).
    var builtIn: Bool? = nil

    /// The test pictures that come with the app, one per role; empty in a copy of the app without them.
    static var builtInSet: [PhotoSlot] {
        guard BuiltInTestPhotos.available else { return [] }
        return PhotoRole.allCases.map { PhotoSlot(role: $0, name: BuiltInTestPhotos.fileName(for: $0), bookmark: Data(), builtIn: true) }
    }

    /// The file of this photograph: the built-in picture, or the bookmarked file of the user.
    var url: URL? {
        builtIn == true ? BuiltInTestPhotos.url(for: role) : Bookmarks.resolve(bookmark)
    }
}

/// A sheet printed from the assistant: when, and on which printer and paper.
struct PrintedSheet: Codable, Equatable, Sendable {
    var date: Date
    var printer: String
    var paper: String
}

struct ScanEntry: Codable, Equatable, Sendable {
    var name: String
    var bookmark: Data
    var result: ChartScanResult?
    var error: String?
    /// How the file was saved, read when it is analysed.
    var info: ScanFileInfo?
}

/// The two ColorChecker scans: the scanner check, and the same chart again on measuring day.
enum ColorCheckerSlot: Sendable {
    case first, again
}

/// Everything the assistant remembers between the steps (and between days: print, wait 24 h, scan).
struct ValidationSessionData: Codable, Equatable {
    var mode: ValidationMode = .scanner
    var referenceID: String = ReferenceSet.defaultID
    var importedReference: ReferenceSet?
    var photos: [PhotoSlot] = []
    var plan: [PlanItem] = []
    var exportFolderName: String?
    var exportFolderBookmark: Data?
    var exportedAt: Date?
    var checklist: [String: Bool] = [:]
    var record: String = ""
    var scannerProfileName: String?
    var scannerProfileBookmark: Data?
    /// SHA-256 of the scanner profile last used for a measurement, for the report.
    var scannerProfileDigest: Data?
    var colorCheckerScanName: String?
    var colorCheckerScanBookmark: Data?
    var corners: [[Double]] = []
    var scannerCheck: ScannerCheckResult?
    var againScanName: String?
    var againScanBookmark: Data?
    var againCorners: [[Double]] = []
    var againCheck: ScannerCheckResult?
    var scans: [String: ScanEntry] = [:]
    var visual: [VisualVerdict] = []
    /// The printer profile the files to print were made with: its SHA-256 and its name, for the report.
    var printerProfileDigest: Data?
    var printerProfileName: String?
    /// The sheets printed from the assistant, by code.
    var printed: [String: PrintedSheet] = [:]
    /// A paper other than the borderless Postcard that the user chose to go on with: the sheets
    /// must then all be on it (nil: the borderless Postcard).
    var acceptedPaper: String?

    /// Reads a session written by this or an older version: a field the file does not have (an
    /// older version did not know it) keeps its default instead of making the whole file unreadable.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ValidationSessionData()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            try container.decodeIfPresent(T.self, forKey: key) ?? fallback
        }
        mode = try value(.mode, defaults.mode)
        referenceID = try value(.referenceID, defaults.referenceID)
        importedReference = try container.decodeIfPresent(ReferenceSet.self, forKey: .importedReference)
        photos = try value(.photos, defaults.photos)
        plan = try value(.plan, defaults.plan)
        exportFolderName = try container.decodeIfPresent(String.self, forKey: .exportFolderName)
        exportFolderBookmark = try container.decodeIfPresent(Data.self, forKey: .exportFolderBookmark)
        exportedAt = try container.decodeIfPresent(Date.self, forKey: .exportedAt)
        checklist = try value(.checklist, defaults.checklist)
        record = try value(.record, defaults.record)
        scannerProfileName = try container.decodeIfPresent(String.self, forKey: .scannerProfileName)
        scannerProfileBookmark = try container.decodeIfPresent(Data.self, forKey: .scannerProfileBookmark)
        scannerProfileDigest = try container.decodeIfPresent(Data.self, forKey: .scannerProfileDigest)
        colorCheckerScanName = try container.decodeIfPresent(String.self, forKey: .colorCheckerScanName)
        colorCheckerScanBookmark = try container.decodeIfPresent(Data.self, forKey: .colorCheckerScanBookmark)
        corners = try value(.corners, defaults.corners)
        scannerCheck = try container.decodeIfPresent(ScannerCheckResult.self, forKey: .scannerCheck)?.inReferenceOrder.withProfileKeys
        againScanName = try container.decodeIfPresent(String.self, forKey: .againScanName)
        againScanBookmark = try container.decodeIfPresent(Data.self, forKey: .againScanBookmark)
        againCorners = try value(.againCorners, defaults.againCorners)
        againCheck = try container.decodeIfPresent(ScannerCheckResult.self, forKey: .againCheck)?.inReferenceOrder.withProfileKeys
        scans = try value(.scans, defaults.scans)
        visual = try value(.visual, defaults.visual)
        printerProfileDigest = try container.decodeIfPresent(Data.self, forKey: .printerProfileDigest)
        printerProfileName = try container.decodeIfPresent(String.self, forKey: .printerProfileName)
        printed = try value(.printed, defaults.printed)
        acceptedPaper = try container.decodeIfPresent(String.self, forKey: .acceptedPaper)
    }

    init() {}

    /// Renews every stale bookmark (photos, scans, folders, profiles); returns whether any changed.
    mutating func renewStaleBookmarks() -> Bool {
        var changed = false
        func renew(_ bookmark: inout Data) {
            if let fresh = Bookmarks.renewed(bookmark) { bookmark = fresh; changed = true }
        }
        func renewOptional(_ bookmark: inout Data?) {
            if let current = bookmark, let fresh = Bookmarks.renewed(current) { bookmark = fresh; changed = true }
        }
        for index in photos.indices where photos[index].builtIn != true { renew(&photos[index].bookmark) }
        for code in Array(scans.keys) { if var entry = scans[code] { renew(&entry.bookmark); scans[code] = entry } }
        renewOptional(&exportFolderBookmark)
        renewOptional(&scannerProfileBookmark)
        renewOptional(&colorCheckerScanBookmark)
        renewOptional(&againScanBookmark)
        return changed
    }

    /// A session of 0.0.11 or earlier holds the retired synthetic pictures. Until its files are
    /// exported they are replaced: the retired slots and the plan go, and a session that used the
    /// built-in pictures gets the new ones. An exported session is finished as it was printed.
    /// Returns whether anything changed.
    /// The same holds for a plan that prints each version of a photograph on its own sheet: it is
    /// made again with one sheet per photograph.
    mutating func retireOldPhotoRoles() -> Bool {
        let retiredInPlan = plan.contains { $0.content.photoRole?.isRetired ?? false }
        let separateSheets = plan.contains { if case .photo = $0.content { return true } else { return false } }
        guard exportedAt == nil, retiredInPlan || separateSheets || photos.contains(where: { $0.role.isRetired }) else { return false }
        let usedBuiltIn = !photos.isEmpty && photos.allSatisfy { $0.builtIn == true }
        photos.removeAll { $0.role.isRetired }
        if usedBuiltIn && BuiltInTestPhotos.available {
            photos = PhotoSlot.builtInSet
        }
        plan = []
        scans = [:]
        printed = [:]
        visual.removeAll { PhotoRole(rawValue: $0.photoRole)?.isRetired ?? false }
        return true
    }

    var reference: ReferenceSet {
        if let importedReference, importedReference.id == referenceID { return importedReference }
        return ReferenceSet.builtIn(id: referenceID) ?? .default
    }

    // MARK: The two ColorChecker scans

    func checkerScanName(_ slot: ColorCheckerSlot) -> String? { slot == .first ? colorCheckerScanName : againScanName }
    func checkerScanBookmark(_ slot: ColorCheckerSlot) -> Data? { slot == .first ? colorCheckerScanBookmark : againScanBookmark }
    func corners(_ slot: ColorCheckerSlot) -> [[Double]] { slot == .first ? corners : againCorners }
    func check(_ slot: ColorCheckerSlot) -> ScannerCheckResult? { slot == .first ? scannerCheck : againCheck }

    mutating func setCorners(_ points: [[Double]], _ slot: ColorCheckerSlot) {
        if slot == .first { corners = points; scannerCheck = nil } else { againCorners = points; againCheck = nil }
    }

    mutating func setCheck(_ result: ScannerCheckResult?, _ slot: ColorCheckerSlot) {
        if slot == .first { scannerCheck = result } else { againCheck = result }
    }

    mutating func setCheckerScan(name: String?, bookmark: Data?, _ slot: ColorCheckerSlot) {
        if slot == .first { colorCheckerScanName = name; colorCheckerScanBookmark = bookmark } else { againScanName = name; againScanBookmark = bookmark }
        setCorners([], slot)
    }

    /// Both ColorChecker results are no longer valid (another reference or scanner profile).
    mutating func clearCheckerResults() {
        scannerCheck = nil
        againCheck = nil
    }

    /// The scan the chart scans must match: the ColorChecker of measuring day, else the first.
    var referenceScanInfo: ScanFileInfo? { againCheck?.scanInfo ?? scannerCheck?.scanInfo }

    var recheckComparison: RecheckComparison? { recheck(in: .interface) }

    func recheck(in w: ReportWording) -> RecheckComparison? { RecheckComparison(first: scannerCheck, again: againCheck, w) }

    /// How each analysed chart scan was saved differently from the ColorChecker scan.
    var scanDifferences: [String: [String]] { scanDifferences(in: .interface) }

    func scanDifferences(in w: ReportWording) -> [String: [String]] {
        guard let reference = referenceScanInfo else { return [:] }
        var out: [String: [String]] = [:]
        for (code, entry) in scans {
            if let info = entry.info {
                let differences = info.differences(from: reference, w)
                if !differences.isEmpty { out[code] = differences }
            }
        }
        return out
    }

    var chartResults: [ChartVariant: ChartScanResult] {
        var out: [ChartVariant: ChartScanResult] = [:]
        for item in plan {
            if let variant = item.chartVariant, let result = scans[item.code]?.result { out[variant] = result }
        }
        return out
    }
}
