import Foundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// A sheet kept by the app: waiting in the print queue, or printed (the history).
///
/// What is kept is the sheet exactly as the printer receives it: the printer's own raster
/// (PrintRaster), made from the corrected copies with the settings of the time and stored
/// losslessly (PNG). Printing it again sends the same dots: nothing is converted, corrected,
/// cropped or rescaled again, as long as the same paper is chosen (on another paper the whole
/// sheet is fitted into it, proportions kept).
struct PrintRecord: Codable, Identifiable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        /// Waiting in the queue.
        case queued
        /// Handed to the print system; whether it came out could not be followed (yet).
        case sent
        /// The print system reported the job completed.
        case printed
        /// The job was cancelled or stopped by the print system.
        case failed
    }

    var id = UUID()
    var title: String
    /// The file names of the photos on the sheet (the originals are never touched).
    var photos: [String]
    /// The settings the corrected copies were made with; black point compensation as it was applied
    /// (up to 2.0.2 as it was set, see `appliedBlackPointCompensation`).
    var intent: String
    var blackPointCompensation: Bool
    var profile: String
    var layout: Int
    var fit: String
    /// The printer and paper the sheet was made for (queued) or printed on.
    var printer: String
    var paper: String
    /// Where the raster lies on the paper, in printer dots: the printable area, or past the paper on
    /// every side on the borderless Postcard (BorderlessRaster; up to 2.0.1 the paper itself).
    var area: PrintRaster.PixelRect
    var created: Date
    var state: State
    var sent: Date?
    var finished: Date?
    /// Why a sheet did not print (from the print system).
    var problem: String?
    /// Whether the sheet's raster is still kept (the oldest are let go, see `PrintRecordStore`).
    var hasSheet = true
    /// The frame drawn around the photos (1.2; nil or "plain": none) and, with several photos per
    /// sheet, the white border between them and at the edge in millimetres.
    var frame: String?
    var gapBetween: Double?
    var gapEdge: Double?
    /// The frame of each photo, in the order of `photos`, when some photo had a frame of its own
    /// (1.2); nil: every photo had `frame`.
    var frames: [String]? = nil
    /// The PhotoPrism photo (its UID) of each photo, in the order of `photos`, nil for one that
    /// did not come from PhotoPrism (1.3); nil: none did. Marks them as printed in the library.
    var photoPrism: [String?]? = nil
    /// The same for the photos from Immich.
    var immich: [String?]? = nil
    /// Made for the Postcard with a border because that was chosen (AppSettings.printsWithBorder):
    /// printed on it again. nil for the sheets of before, also those that went out on it by mistake.
    var withBorder: Bool? = nil
    /// How many copies of the sheet were asked for in the print dialog (nil: one).
    var copies: Int? = nil
    /// The copies known to be out while the others are still to come (the paper ran out in between); nil: not known.
    var copiesOut: Int? = nil
    /// One photo per sheet with a white margin: its width and what was added below the photo, in millimetres.
    var margin: Double? = nil
    var marginBelow: Double? = nil
    /// The adjustments of each photo, in the order of `photos` (2.3); nil: none had any.
    var adjustments: [PhotoAdjustments]? = nil
    /// The areas to measure on a scan of the print, and what was measured, when it is to be checked with
    /// the scanner; its sheet is then always kept.
    var scanCheck: ScanCheck? = nil
    /// The number of its job in the print system: with it the sheet is followed again when the app was
    /// closed while it printed.
    var job: Int? = nil

    /// Sent, and how it ended is not known yet. One that could not be followed to the end is `sent` too, with a `finished` date.
    var isOnTheWay: Bool { state == .sent && finished == nil }

    /// Whether the sheet goes on `area` as it was made; if not, it is fitted into it.
    func isMade(for area: PrintRaster.PixelRect) -> Bool {
        let borderless = [SheetPaper.borderless.area, BorderlessRaster.postcard.area]
        return area == self.area || borderless.contains(area) && borderless.contains(self.area)
    }

    /// The sheets of paper it took, for the supplies count.
    var sheetsUsed: Int { max(1, copies ?? 1) }

    /// Those of them not known to be out.
    var sheetsToCome: Int { max(0, sheetsUsed - (copiesOut ?? 0)) }

    /// The frames drawn, each named once (none: empty).
    var frameStyles: [SheetStyle] {
        let names = frames ?? [frame ?? SheetStyle.plain.rawValue]
        var seen: [SheetStyle] = []
        for style in names.compactMap(SheetStyle.init(rawValue:)) where style != .plain && !seen.contains(style) {
            seen.append(style)
        }
        return seen
    }

    /// Whether black point compensation was applied. The profile built into the app is ICC v4: with
    /// it Perceptual and Saturation always apply it, also where an older record holds "off".
    var appliedBlackPointCompensation: Bool {
        blackPointCompensation || profile == BuiltInProfile.fileName && intent != RenderingIntent.relativeColorimetric.rawValue
    }

    /// The settings used, in words (in the language chosen now).
    var settingsSummary: String {
        let intentTitle = RenderingIntent(rawValue: intent)?.title ?? intent
        let sheet = SheetLayout(rawValue: layout)?.title ?? ""
        let bpc = appliedBlackPointCompensation ? tr("yes") : tr("no")
        if scanCheck?.chart != nil { return trf("%@ · BPC %@", intentTitle, bpc) }
        var parts = [trf("%@ · BPC %@", intentTitle, bpc), sheet]
        if layout == 1, fit == PrintFit.fill.rawValue, frameStyles.isEmpty {
            parts.append(PrintFit.fill.title)
        }
        let locale = Localizer.shared.language.locale
        func mm(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1)).locale(locale)) }
        if layout == 1, let margin, frameStyles.isEmpty {
            let below = marginBelow ?? 0
            parts.append(below > 0 ? trf("white margin %@ mm, %@ mm more below", mm(margin), mm(below)) : trf("white margin %@ mm", mm(margin)))
        }
        if layout > 1, let gapBetween, let gapEdge {
            parts.append(trf("border %@ / %@ mm", mm(gapBetween), mm(gapEdge)))
        }
        parts.append(contentsOf: frameStyles.map(\.title))
        if let first = adjustments?.first, let adjustments, adjustments.contains(where: { !$0.isNone }) {
            // The same for every photo (or one photo, or copies of one): the values; otherwise only that there are some.
            parts.append(adjustments.allSatisfy { $0 == first } ? trf("adjusted: %@", first.summary) : tr("adjusted photos"))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// When the sheet was printed, or queued.
    var date: Date { sent ?? created }
}

/// What is left in the printer, as counted by the app: each sheet sent takes one print from the
/// ink cassette and one sheet from the paper cassette; a sheet the print system reports as not
/// printed gives them back. nil: not counted (the user has not said what was loaded).
struct Supplies: Codable, Equatable, Sendable {
    /// Prints left in the ink cassette, and how many it had when loaded.
    var inkLeft: Int?
    var inkCapacity: Int?
    /// Sheets left in the paper cassette.
    var paperLeft: Int?
    /// Sheets sent beyond what was left (nil: none): they wait for a new cassette, or do not print. Without them, more would
    /// be given back than was taken.
    var inkOwed: Int?
    var paperOwed: Int?
    /// Sheets counted since the last reset (for the user's own bookkeeping).
    var printedSinceReset = 0
    var resetDate: Date?
    /// While the app asks how many sheets were loaded (PaperReload): those that the cassette put back has given or will give
    /// to sheets already sent. nil: no question. It goes with the question, so it is not kept between launches.
    private(set) var takenSinceReload: Int?

    enum CodingKeys: String, CodingKey { case inkLeft, inkCapacity, paperLeft, inkOwed, paperOwed, printedSinceReset, resetDate }

    /// The ink cassettes Canon sells for the CP1500 at Postcard size, in prints per cassette:
    /// KP-36IP and KP-108IN (36), RP-54 and RP-108 (54); the Card-size labels have 18.
    static let inkCassetteSizes = [36, 54, 18]
    /// The paper cassette takes up to 18 sheets.
    static let paperCassetteCapacity = 18

    /// `onTheWay`: the sheets already sent that have not come out yet, which will use the new cassette.
    mutating func loadInk(prints: Int, onTheWay: Int = 0) {
        inkCapacity = max(1, prints)
        inkLeft = max(1, prints)
        inkOwed = nil
        Self.take(onTheWay, from: &inkLeft, owed: &inkOwed)
    }

    /// The cassette is back, and `onTheWay` sheets are still to come out of it; nil: the question is over.
    mutating func cassetteIsBack(onTheWay: Int?) { takenSinceReload = onTheWay }

    mutating func loadPaper(sheets: Int, onTheWay: Int = 0) {
        paperLeft = min(max(0, sheets), Self.paperCassetteCapacity)
        paperOwed = nil
        takenSinceReload = nil
        Self.take(onTheWay, from: &paperLeft, owed: &paperOwed)
    }

    /// The user's own count takes the place of the app's.
    mutating func correctInk(to prints: Int?) {
        inkLeft = prints
        inkOwed = nil
        if prints == nil { inkCapacity = nil }
    }

    mutating func correctPaper(to sheets: Int?) {
        paperLeft = sheets
        paperOwed = nil
    }

    mutating func consume(_ sheets: Int = 1) {
        guard sheets > 0 else { return }
        Self.take(sheets, from: &inkLeft, owed: &inkOwed)
        Self.take(sheets, from: &paperLeft, owed: &paperOwed)
        printedSinceReset += sheets
        takenSinceReload = takenSinceReload.map { $0 + sheets }
    }

    private static func take(_ sheets: Int, from left: inout Int?, owed: inout Int?) {
        guard let before = left, sheets > 0 else { return }
        left = max(0, before - sheets)
        if sheets > before { owed = (owed ?? 0) + sheets - before }
    }

    private static func putBack(_ sheets: Int, to left: inout Int?, owed: inout Int?, atMost capacity: Int) {
        guard let before = left else { return }
        let settled = min(sheets, owed ?? 0)
        if let debt = owed { owed = debt > settled ? debt - settled : nil }
        left = max(before, min(capacity, before + sheets - settled))
    }

    /// A sheet counted when it was sent did not print.
    mutating func giveBack(_ sheets: Int = 1) {
        guard sheets > 0 else { return }
        Self.putBack(sheets, to: &inkLeft, owed: &inkOwed, atMost: inkCapacity ?? Int.max)
        Self.putBack(sheets, to: &paperLeft, owed: &paperOwed, atMost: Self.paperCassetteCapacity)
        printedSinceReset = max(0, printedSinceReset - sheets)
        takenSinceReload = takenSinceReload.map { max(0, $0 - sheets) }
    }

    mutating func resetCount(at date: Date = Date()) {
        printedSinceReset = 0
        resetDate = date
    }

    /// A sentence when the count says that `sheets` more sheets will not all print; nil otherwise.
    func shortage(for sheets: Int) -> String? {
        var sentences: [String] = []
        if let inkLeft, inkLeft < sheets {
            sentences.append(inkLeft == 0
                ? tr("By the app's count the ink cassette is used up: load a new one and tell the app in the Print Queue window.")
                : trn(inkLeft, one: "By the app's count the ink cassette has 1 print left.", other: "By the app's count the ink cassette has %d prints left."))
        }
        if let paperLeft, paperLeft < sheets {
            sentences.append(paperLeft == 0
                ? tr("By the app's count the paper cassette is empty: load paper and tell the app in the Print Queue window.")
                : trn(paperLeft, one: "By the app's count 1 sheet of paper is left in the cassette.", other: "By the app's count %d sheets of paper are left in the cassette."))
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }
}

/// The print queue, the history of printed sheets and the supplies count, kept between launches
/// in the app's own folder (Application Support): `records.json` and one PNG per sheet.
@MainActor
@Observable
final class PrintRecordStore {
    enum StoreError: LocalizedError {
        case noFolder
        case missingSheet(String)
        case unwritable(String)

        var errorDescription: String? {
            switch self {
            case .noFolder: tr("The app's folder for the print queue cannot be used.")
            case .missingSheet(let title): trf("The sheet “%@” is no longer kept.", title)
            case .unwritable(let title): trf("The sheet “%@” could not be stored.", title)
            }
        }
    }

    struct Stored: Codable {
        var version = 1
        var records: [PrintRecord]
        var supplies: Supplies
        /// Records left out on reading because they could not be read (not written).
        var unreadable = 0

        enum CodingKeys: String, CodingKey { case version, records, supplies }

        init(records: [PrintRecord], supplies: Supplies) {
            self.records = records
            self.supplies = supplies
        }

        /// One record that cannot be read (a hand edit, a newer app's state) is left out, not the
        /// whole list; supplies that cannot be read start uncounted.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            let lossy = try container.decode([Lossy].self, forKey: .records)
            records = lossy.compactMap(\.record)
            unreadable = lossy.count - records.count
            supplies = (try? container.decodeIfPresent(Supplies.self, forKey: .supplies)) ?? Supplies()
        }

        private struct Lossy: Decodable {
            var record: PrintRecord?
            init(from decoder: Decoder) throws { record = try? PrintRecord(from: decoder) }
        }
    }

    /// Every record, in queue order for the queued ones (the others are shown by date).
    private(set) var records: [PrintRecord] = []

    /// The photos of a photo server on sheets sent to the printer (not those only queued, nor the ones
    /// that did not print), with when they were last sent.
    func prints(from service: PhotoService) -> [String: Date] {
        var prints: [String: Date] = [:]
        for record in records where record.state == .sent || record.state == .printed {
            for case let uid? in (service == .immich ? record.immich : record.photoPrism) ?? [] where (prints[uid] ?? .distantPast) < record.date {
                prints[uid] = record.date
            }
        }
        return prints
    }
    private(set) var supplies = Supplies()
    /// Set when the store could not be read or saved, or its folder could not be reached. A
    /// problem on reading or with the folder stays for the whole run (a later save that works does
    /// not hide it); a problem on saving goes once a save works again.
    var storageWarning: String? {
        let parts = [notice, saveProblem].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
    private var notice: String?
    /// The sheets being printed again now.
    @ObservationIgnored private var held: Set<PrintRecord.ID> = []
    private var saveProblem: String?
    /// The list on disk could neither be read nor set aside: it is never written over.
    private var saveBlocked = false
    /// Where the list and the sheets are kept (see `relocate(to:)`).
    private(set) var folder: URL?

    /// Printed sheets whose raster is kept for printing again (the oldest are let go first;
    /// lowering it lets go of the sheets beyond it at once).
    var keptSheets: Int {
        didSet {
            guard keptSheets != oldValue else { return }
            prune()
            save()
        }
    }
    /// Printed sheets listed in the history.
    let keptRecords: Int

    init(folder: URL? = PrintRecordStore.defaultFolder, keptSheets: Int = AppSettings.defaultKeptSheets, keptRecords: Int = 500) {
        self.folder = folder
        self.keptSheets = max(1, keptSheets)
        self.keptRecords = keptRecords
        load()
    }

    /// The subfolder used inside a folder chosen in Settings: nothing else there is touched.
    nonisolated static let chosenSubfolderName = "\(AppEdition.current.appName) records"

    /// Where the records go for a folder chosen in Settings (nil: the app's own folder).
    nonisolated static func folder(in chosen: URL?) -> URL? {
        guard let chosen else { return defaultFolder }
        return chosen.appendingPathComponent(chosenSubfolderName, isDirectory: true)
    }

    /// A problem to show (for example: the chosen folder cannot be reached).
    func warn(_ text: String) { notice = text }

    /// Moves the list and the sheets to `target`. A list already there (a folder used before) is
    /// kept and merged. The old files are deleted only once everything is in the new place; on
    /// any error nothing changes.
    func relocate(to target: URL) throws {
        let fileManager = FileManager.default
        if let folder, folder.standardizedFileURL.path == target.standardizedFileURL.path { return }
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        // The same folder by another path (a link, other capitals): what was "moved" would be deleted.
        if let folder, Self.isSameFolder(folder, target) { return }
        var merged = records
        var unreadableThere = 0
        let targetIndex = target.appendingPathComponent("records.json")
        if fileManager.fileExists(atPath: targetIndex.path) {
            let there = try Self.decode(Data(contentsOf: targetIndex))
            let known = Set(merged.map(\.id))
            merged.append(contentsOf: there.records.filter { !known.contains($0.id) })
            unreadableThere = there.unreadable
        }
        var copied: [URL] = []
        var aside: URL?
        do {
            if unreadableThere > 0 {
                // As at launch: the list there is about to be written again without what could not be read.
                let kept = Self.asideURL(for: targetIndex)
                try fileManager.copyItem(at: targetIndex, to: kept)
                copied.append(kept)
                aside = kept
            }
            for record in records where record.hasSheet {
                guard let source = sheetURL(record.id), fileManager.fileExists(atPath: source.path) else { continue }
                let destination = target.appendingPathComponent(source.lastPathComponent)
                if fileManager.fileExists(atPath: destination.path) { continue }
                try fileManager.copyItem(at: source, to: destination)
                copied.append(destination)
            }
            try Self.encode(Stored(records: merged, supplies: supplies)).write(to: targetIndex, options: .atomic)
        } catch {
            copied.forEach { try? fileManager.removeItem(at: $0) }
            throw error
        }
        let old = folder
        let oldRecords = records
        let oldListIsUnread = saveBlocked
        saveBlocked = false
        folder = target
        records = merged
        markMissingSheets()
        prune()
        save()
        if let old {
            for record in oldRecords {
                try? fileManager.removeItem(at: old.appendingPathComponent("\(record.id.uuidString).png"))
            }
            if !oldListIsUnread { try? fileManager.removeItem(at: old.appendingPathComponent("records.json")) }
        }
        notice = aside.map { Self.leftOutNotice(unreadableThere, keptAs: $0) }
    }

    /// Takes back the sheets that were kept in `other` (the app's own folder) while the chosen
    /// folder could not be reached at launch: they join this list, their files are moved here.
    /// Returns how many records came back; on any error nothing changes.
    @discardableResult
    func takeIn(from other: URL) throws -> Int {
        let fileManager = FileManager.default
        guard let folder, folder.standardizedFileURL.path != other.standardizedFileURL.path,
              !Self.isSameFolder(folder, other) else { return 0 }
        let otherIndex = other.appendingPathComponent("records.json")
        guard fileManager.fileExists(atPath: otherIndex.path) else { return 0 }
        let there = try Self.decode(Data(contentsOf: otherIndex))
        let known = Set(records.map(\.id))
        let arrivals = there.records.filter { !known.contains($0.id) }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var copied: [URL] = []
        do {
            for record in arrivals where record.hasSheet {
                let source = other.appendingPathComponent("\(record.id.uuidString).png")
                let destination = folder.appendingPathComponent(source.lastPathComponent)
                guard fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: destination.path) else { continue }
                try fileManager.copyItem(at: source, to: destination)
                copied.append(destination)
            }
        } catch {
            copied.forEach { try? fileManager.removeItem(at: $0) }
            throw error
        }
        records.append(contentsOf: arrivals)
        // The newer list counted the latest sheets.
        func modified(_ url: URL?) -> Date? {
            guard let url, let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { return nil }
            return attributes[.modificationDate] as? Date
        }
        let otherDate = modified(otherIndex)
        let ownDate = modified(indexURL)
        if let otherDate, otherDate > (ownDate ?? .distantPast) { supplies = there.supplies }
        markMissingSheets()
        prune()
        save()
        guard saveProblem == nil else { return 0 }
        for record in there.records {
            try? fileManager.removeItem(at: other.appendingPathComponent("\(record.id.uuidString).png"))
        }
        var leftOut: String?
        if there.unreadable > 0 {
            // Kept aside where it is, with the sheets this app could not read.
            let aside = Self.asideURL(for: otherIndex)
            if (try? fileManager.moveItem(at: otherIndex, to: aside)) != nil { leftOut = Self.leftOutNotice(there.unreadable, keptAs: aside) }
        } else {
            try? fileManager.removeItem(at: otherIndex)
        }
        if let leftOut { notice = leftOut }
        if !arrivals.isEmpty {
            notice = trn(arrivals.count,
                         one: "1 sheet kept in the app's own folder while the chosen folder could not be reached is back in the print queue and history.",
                         other: "%d sheets kept in the app's own folder while the chosen folder could not be reached are back in the print queue and history.")
                + (leftOut.map { " " + $0 } ?? "")
        }
        return arrivals.count
    }

    /// Whether two paths lead to the same folder on disk (false when one does not exist).
    nonisolated static func isSameFolder(_ a: URL, _ b: URL) -> Bool {
        func identity(_ url: URL) -> (any NSObjectProtocol)? {
            // A URL of its own: resource values are cached in the URL.
            let fresh = URL(fileURLWithPath: url.resolvingSymlinksInPath().path, isDirectory: true)
            return (try? fresh.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier
        }
        guard let first = identity(a), let second = identity(b) else { return false }
        return first.isEqual(second)
    }

    nonisolated static var defaultFolder: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("SELPHY CP1500 Print", isDirectory: true)
            .appendingPathComponent("Print records", isDirectory: true)
    }

    /// The sheets waiting, in the order they will print.
    var queue: [PrintRecord] { records.filter { $0.state == .queued } }

    /// The sheets sent to the printer, newest first.
    var history: [PrintRecord] {
        records.filter { $0.state != .queued }.sorted { $0.date > $1.date }
    }

    func record(_ id: PrintRecord.ID) -> PrintRecord? { records.first { $0.id == id } }

    func sheetURL(_ id: PrintRecord.ID) -> URL? {
        folder?.appendingPathComponent("\(id.uuidString).png")
    }

    // MARK: Adding

    /// Adds a sheet (its raster stored first); returns the new record.
    @discardableResult
    func add(_ record: PrintRecord, sheet: PrintRaster.Bitmap) throws -> PrintRecord {
        guard let folder, let url = sheetURL(record.id) else { throw StoreError.noFolder }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try Self.write(sheet, to: url)
        } catch {
            throw StoreError.unwritable(record.title)
        }
        return insert(record)
    }

    /// The same, with the sheet's file written off the main thread (the window stays responsive
    /// while a batch of sheets is stored).
    @discardableResult
    func add(_ record: PrintRecord, writing sheet: PrintRaster.Bitmap) async throws -> PrintRecord {
        guard let folder, let url = sheetURL(record.id) else { throw StoreError.noFolder }
        let title = record.title
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                try Self.write(sheet, to: url)
            } catch {
                throw StoreError.unwritable(title)
            }
        }.value
        // The list moved to another folder meanwhile (Settings): the file follows it.
        if let now = sheetURL(record.id), now != url {
            do {
                try FileManager.default.moveItem(at: url, to: now)
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw StoreError.unwritable(title)
            }
        }
        return insert(record)
    }

    private func insert(_ record: PrintRecord) -> PrintRecord {
        var stored = record
        stored.hasSheet = true
        records.append(stored)
        if stored.state != .queued, stored.state != .failed { supplies.consume(stored.sheetsUsed) }
        prune()
        save()
        return stored
    }

    /// A sheet already stored, as a new record (a reprint, or the same sheet queued again).
    @discardableResult
    func duplicate(_ id: PrintRecord.ID, as state: PrintRecord.State, printer: String? = nil, paper: String? = nil,
                   copies: Int = 1, job: Int? = nil, at date: Date = Date()) throws -> PrintRecord {
        guard let original = record(id) else { throw StoreError.missingSheet("") }
        guard original.hasSheet, let source = sheetURL(id), FileManager.default.fileExists(atPath: source.path) else {
            throw StoreError.missingSheet(original.title)
        }
        var copy = original
        copy.id = UUID()
        copy.created = date
        copy.state = state
        copy.sent = state == .queued ? nil : date
        copy.finished = nil
        copy.problem = nil
        copy.copies = copies > 1 ? copies : nil
        copy.copiesOut = nil
        copy.job = job
        // The same areas on another print: measured on its own, and compared with this one.
        copy.scanCheck?.measurements = []
        if let printer { copy.printer = printer }
        if let paper { copy.paper = paper }
        guard let target = sheetURL(copy.id) else { throw StoreError.noFolder }
        do {
            try FileManager.default.copyItem(at: source, to: target)
        } catch {
            throw StoreError.unwritable(original.title)
        }
        records.append(copy)
        if state != .queued, state != .failed { supplies.consume(copy.sheetsUsed) }
        prune()
        save()
        return copy
    }

    // MARK: State

    /// A queued sheet was handed to the print system.
    func markSent(_ id: PrintRecord.ID, printer: String, paper: String, copies: Int = 1, job: Int? = nil, at date: Date = Date()) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let wasCounted = records[index].state != .queued && records[index].state != .failed
        records[index].state = .sent
        records[index].sent = date
        records[index].printer = printer
        records[index].paper = paper
        records[index].job = job
        records[index].finished = nil
        records[index].problem = nil
        if !wasCounted {
            records[index].copies = copies > 1 ? copies : nil
            records[index].copiesOut = nil
            supplies.consume(records[index].sheetsUsed)
        }
        prune()
        save()
    }

    /// How a sent sheet ended: printed, or not (the supplies counted for it are given back).
    func markFinished(_ id: PrintRecord.ID, printed: Bool, problem: String? = nil, at date: Date = Date()) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].state == .sent else { return }
        records[index].state = printed ? .printed : .failed
        records[index].finished = date
        records[index].problem = printed ? nil : problem
        if !printed { supplies.giveBack(records[index].sheetsToCome) }
        save()
    }

    /// How following a sheet ended.
    func markEnded(_ id: PrintRecord.ID, _ result: PrintMonitor.Progress) {
        switch result {
        case .completed: markFinished(id, printed: true)
        case .failed(let reason): markFinished(id, printed: false, problem: reason)
        case .unconfirmed: settle(id, problem: tr("The printer did not confirm this print: check whether the sheet came out."))
        case .connecting, .printing, .unknown: settle(id)
        }
    }

    /// A sent sheet that is not followed any longer: it stays "sent", as nobody can say how it ended.
    private func settle(_ id: PrintRecord.ID, problem: String? = nil) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].isOnTheWay else { return }
        records[index].finished = Date()
        records[index].problem = problem
        save()
    }

    /// The job of a sheet sent through the print dialog's own way, known only once it is followed.
    func setJob(_ job: Int, for id: PrintRecord.ID) {
        guard let index = records.firstIndex(where: { $0.id == id }), records[index].isOnTheWay else { return }
        records[index].job = job
        save()
    }

    // MARK: The check with the scanner

    /// Gives a sheet its areas to measure, or (nil) takes them away with their measurements.
    func setScanCheck(_ check: ScanCheck?, for id: PrintRecord.ID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].scanCheck = check
        prune()
        save()
    }

    /// After a sheet with areas to measure was printed: in black and white there are no colours to compare, and on
    /// another paper than its own (`refitted`) the white around it is gone.
    func adaptScanCheck(of id: PrintRecord.ID, refitted: Bool, isGrayscale: Bool) {
        guard let record = record(id), var check = record.scanCheck, refitted || isGrayscale else { return }
        check.forgetWhite(outside: record.area)
        setScanCheck(isGrayscale ? nil : check, for: id)
    }

    func addScanMeasurement(_ measurement: ScanCheck.Measurement, to id: PrintRecord.ID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].scanCheck?.measurements.append(measurement)
        save()
    }

    // MARK: Queue order

    /// Moves a queued sheet one place up (negative) or down (positive) in the queue.
    func move(_ id: PrintRecord.ID, by offset: Int) {
        let queued = records.indices.filter { records[$0].state == .queued }
        guard let position = queued.firstIndex(where: { records[$0].id == id }) else { return }
        let target = position + offset
        guard queued.indices.contains(target) else { return }
        records.swapAt(queued[position], queued[target])
        save()
    }

    /// Removes records and their sheets.
    func remove(_ ids: Set<PrintRecord.ID>) {
        guard !ids.isEmpty else { return }
        for id in ids { if let url = sheetURL(id) { try? FileManager.default.removeItem(at: url) } }
        records.removeAll { ids.contains($0.id) }
        save()
    }

    /// Empties the history (the queue stays).
    func clearHistory() {
        remove(Set(records.filter { $0.state != .queued }.map(\.id)))
    }

    // MARK: Supplies

    /// The sheets sent that have not come out yet.
    private var sheetsOnTheWay: Int { records.filter(\.isOnTheWay).reduce(0) { $0 + $1.sheetsToCome } }

    /// When the paper ends part of the way through the copies of a sheet, those already out took none of the new paper. Nobody
    /// tells how many they are, but the count does: what was sent beyond the paper there was (`paperOwed`) is what is still to
    /// come. Only the first sheet on its way can be half done; where the count does not add up, it is taken whole.
    private func noteCopiesOut() {
        guard let owed = supplies.paperOwed,
              let first = records.indices.filter({ records[$0].isOnTheWay }).min(by: { records[$0].date < records[$1].date }) else { return }
        let whole = records[first].sheetsToCome, left = owed - (sheetsOnTheWay - whole)
        // (Not finished yet: one at least is to come.)
        guard whole > 1, left >= 0, left < whole else { return }
        records[first].copiesOut = records[first].sheetsUsed - max(1, left)
    }

    /// The paper cassette was put back, and the user is asked what is in it: from now on what it gives is counted, so that the
    /// answer is right whenever it comes.
    func cassetteIsBack() {
        noteCopiesOut()
        updateSupplies { $0.cassetteIsBack(onTheWay: sheetsOnTheWay) }
    }

    /// The question was answered, or taken away.
    func cassetteQuestionIsOver() {
        if supplies.takenSinceReload != nil { supplies.cassetteIsBack(onTheWay: nil) }
    }

    func loadInk(prints: Int) { updateSupplies { $0.loadInk(prints: prints, onTheWay: sheetsOnTheWay) } }

    /// `whenCassetteCameBack`: the sheets that were in it then (`cassetteIsBack`), not now.
    func loadPaper(sheets: Int, whenCassetteCameBack: Bool = false) {
        if whenCassetteCameBack, let taken = supplies.takenSinceReload {
            updateSupplies { $0.loadPaper(sheets: sheets, onTheWay: taken) }
        } else {
            noteCopiesOut()
            updateSupplies { $0.loadPaper(sheets: sheets, onTheWay: sheetsOnTheWay) }
        }
    }

    func updateSupplies(_ change: (inout Supplies) -> Void) {
        change(&supplies)
        save()
    }

    // MARK: Sheets

    /// The file of a stored sheet (checked to be there), to be read when it is printed.
    func storedSheet(_ id: PrintRecord.ID) throws -> URL {
        let title = record(id)?.title ?? ""
        guard record(id)?.hasSheet ?? false, let url = sheetURL(id), FileManager.default.fileExists(atPath: url.path) else {
            throw StoreError.missingSheet(title)
        }
        return url
    }

    /// The stored sheet, as the 8-bit sRGB values it was made of.
    func loadSheet(_ id: PrintRecord.ID) throws -> PrintRaster.Bitmap {
        let title = record(id)?.title ?? ""
        guard let url = sheetURL(id), let bitmap = Self.read(url) else { throw StoreError.missingSheet(title) }
        return bitmap
    }

    /// Writes the raster losslessly (PNG), tagged with the profile the print raster carries.
    nonisolated static func write(_ bitmap: PrintRaster.Bitmap, to url: URL) throws {
        let image = try PrintRaster.image(from: bitmap)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw StoreError.unwritable(url.lastPathComponent)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            // A full disk: no half-written sheet stays behind, which nothing would ever remove.
            try? FileManager.default.removeItem(at: url)
            throw StoreError.unwritable(url.lastPathComponent)
        }
    }

    /// Reads a raster written by `write`: its values are taken as they are (sRGB), never converted.
    nonisolated static func read(_ url: URL) -> PrintRaster.Bitmap? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let tagged = image.copy(colorSpace: PrintRaster.outputSpace) ?? image
        return try? PrintRaster.bitmap(from: tagged)
    }

    // MARK: Keeping

    /// Keeps a sheet while it is printed again: other prints made meanwhile (the dialog can stay open for long)
    /// would let go of it, and its new line could not be made.
    func hold(_ id: PrintRecord.ID) { held.insert(id) }

    func release(_ id: PrintRecord.ID) {
        guard held.remove(id) != nil else { return }
        prune()
        save()
    }

    /// Lets go of the oldest printed sheets' rasters beyond `keptSheets`, and of the oldest
    /// records beyond `keptRecords`. Queued sheets are always kept, and so are those to check with the scanner,
    /// with their rasters: a scan is looked for with them, weeks later too. One being printed again waits (`hold`).
    private func prune() {
        let done = history
        for record in done.filter({ $0.scanCheck == nil }).dropFirst(max(1, keptSheets)) where record.hasSheet && !held.contains(record.id) {
            if let url = sheetURL(record.id) { try? FileManager.default.removeItem(at: url) }
            if let index = records.firstIndex(where: { $0.id == record.id }) { records[index].hasSheet = false }
        }
        let dropped = Set(done.filter { $0.scanCheck == nil }.dropFirst(keptRecords).map(\.id)).subtracting(held)
        if !dropped.isEmpty {
            for id in dropped { if let url = sheetURL(id) { try? FileManager.default.removeItem(at: url) } }
            records.removeAll { dropped.contains($0.id) }
        }
    }

    // MARK: Storage

    private var indexURL: URL? { folder?.appendingPathComponent("records.json") }

    private func load() {
        guard let indexURL, FileManager.default.fileExists(atPath: indexURL.path) else { return }
        let data: Data
        do {
            data = try Data(contentsOf: indexURL)
        } catch {
            // A disk that does not answer, no permission: the list may be fine. Left as it is.
            blockSaving(error)
            return
        }
        do {
            let stored = try Self.decode(data)
            records = stored.records
            supplies = stored.supplies
            if stored.unreadable > 0 {
                // The whole file is kept aside as it was, then the readable records are saved.
                let aside = Self.asideURL(for: indexURL)
                do { try FileManager.default.copyItem(at: indexURL, to: aside) } catch {
                    markMissingSheets()
                    blockSaving(error)
                    return
                }
                notice = Self.leftOutNotice(stored.unreadable, keptAs: aside)
            }
            markMissingSheets()
            prune()
            // Written now, or every launch would find the same sheets again and keep one more copy.
            if stored.unreadable > 0 { save() }
        } catch {
            // Kept aside, never deleted: a new list starts.
            let aside = Self.asideURL(for: indexURL)
            do { try FileManager.default.moveItem(at: indexURL, to: aside) } catch {
                blockSaving(error)
                return
            }
            notice = trf("The print queue and history could not be read, so they start empty. The old file was kept as “%@”.", aside.lastPathComponent)
        }
    }

    /// Nothing is written in this folder for the whole run: the list there would be lost.
    private func blockSaving(_ error: Error) {
        saveBlocked = true
        saveProblem = trf("The print queue and history could not be saved: %@", error.localizedDescription)
    }

    /// A sheet whose file went away cannot be printed again; a queued one is dropped.
    private func markMissingSheets() {
        for index in records.indices where records[index].hasSheet {
            if let url = sheetURL(records[index].id), !FileManager.default.fileExists(atPath: url.path) {
                records[index].hasSheet = false
            }
        }
        records.removeAll { $0.state == .queued && !$0.hasSheet }
    }

    private static func leftOutNotice(_ unreadable: Int, keptAs aside: URL) -> String {
        trn(unreadable,
            one: "1 sheet of the print queue and history could not be read and was left out. The old file was kept as “%@”.",
            other: "%d sheets of the print queue and history could not be read and were left out. The old file was kept as “%@”.",
            aside.lastPathComponent)
    }

    /// Where a list that could not be read is kept aside (never over an earlier one).
    private static func asideURL(for indexURL: URL) -> URL {
        let folder = indexURL.deletingLastPathComponent()
        let stamp = Int(Date().timeIntervalSince1970)
        var url = folder.appendingPathComponent("records-unreadable-\(stamp).json")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("records-unreadable-\(stamp)-\(number).json")
            number += 1
        }
        return url
    }

    static func decode(_ data: Data) throws -> Stored {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Stored.self, from: data)
    }

    private static func encode(_ stored: Stored) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(stored)
    }

    private func save() {
        guard let folder, let indexURL, !saveBlocked else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Self.encode(Stored(records: records, supplies: supplies)).write(to: indexURL, options: .atomic)
            saveProblem = nil
        } catch {
            saveProblem = trf("The print queue and history could not be saved: %@", error.localizedDescription)
        }
    }
}
