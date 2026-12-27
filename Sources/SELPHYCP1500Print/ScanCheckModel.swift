import CoreGraphics
import Foundation
import Observation

/// The work of the window *Check a Print with the Scanner* (ScanCheckView).
@MainActor
@Observable
final class ScanCheckModel {
    let store: PrintRecordStore
    /// The sheet on screen; nil: the newest one to check.
    var chosen: PrintRecord.ID? {
        didSet { if chosen != oldValue { forgetScan(); message = nil } }
    }
    private(set) var isWorking = false
    private(set) var message: PrintReport.Message?
    /// The scan waiting for its corners to be marked by hand, reduced for display.
    private(set) var unaligned: Unaligned?
    @ObservationIgnored private var scan: (image: ScanImage, name: String)?

    struct Unaligned {
        var picture: CGImage
        var size: CGSize
    }

    init(store: PrintRecordStore) { self.store = store }

    /// The sheets with areas to measure, newest first.
    var sheets: [PrintRecord] { store.history.filter { $0.scanCheck != nil } }
    /// The other sheets still kept, which can be checked too.
    var others: [PrintRecord] { store.history.filter { $0.scanCheck == nil && $0.hasSheet && $0.state != .failed } }
    var current: PrintRecord? { sheets.first { $0.id == chosen } ?? sheets.first }

    /// The last measurement of a sheet, and the earlier ones it can be compared with, newest first: of
    /// the same print, or of another print of the same sheet.
    func measurements(of record: PrintRecord) -> [ScanCheck.Measurement] {
        guard let check = record.scanCheck else { return [] }
        return check.measurements.sorted { $0.date > $1.date }
    }

    struct Earlier: Identifiable {
        var record: PrintRecord
        var measurement: ScanCheck.Measurement
        var id: UUID { measurement.id }
    }

    func earlier(than measurement: ScanCheck.Measurement, of record: PrintRecord) -> [Earlier] {
        guard let check = record.scanCheck else { return [] }
        return store.records.flatMap { other -> [Earlier] in
            guard let its = other.scanCheck, its.isComparable(with: check) else { return [] }
            return its.measurements.filter { $0.date < measurement.date }.map { Earlier(record: other, measurement: $0) }
        }.sorted { $0.measurement.date > $1.measurement.date }
    }

    /// The sheet as it lies on the paper, for display and for the search in the scan.
    func sheet(of record: PrintRecord) async -> PrintRaster.Bitmap? {
        guard record.hasSheet, let url = store.sheetURL(record.id) else { return nil }
        let area = record.area
        return await Task.detached(priority: .userInitiated) {
            PrintRecordStore.read(url).map { ScanCheckAnalysis.onPaper($0, area: area) }
        }.value
    }

    /// Chooses the areas of a sheet of the history that was not marked before it was printed.
    func add(_ record: PrintRecord, settings: AppSettings) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        message = nil
        do {
            guard let profile = try settings.readProfile() else { throw ScanCheckAnalysis.Problem.noPrinterProfile }
            guard let sheet = await sheet(of: record) else { throw PrintRecordStore.StoreError.missingSheet(record.title) }
            let check = try await Task.detached(priority: .userInitiated) { try ScanCheckAnalysis.prepare(sheet, printerICC: profile) }.value
            guard !check.areas.isEmpty else {
                message = .init(text: Self.suitability(0) ?? "", kind: .warning)
                return
            }
            store.setScanCheck(check, for: record.id)
            chosen = record.id
            message = Self.suitability(check.areas.count).map { .init(text: $0, kind: .warning) }
        } catch {
            message = .init(text: error.localizedDescription, kind: .error)
        }
    }

    /// What to say of a sheet with few even areas; nil when it has enough.
    static func suitability(_ areas: Int) -> String? {
        if areas == 0 { return tr("There is no even area to measure on this sheet: it cannot be checked with the scanner.") }
        if areas < ScanCheck.least {
            return trn(areas, one: "Only 1 even area was found on this sheet: too few for a check that means something.",
                       other: "Only %d even areas were found on this sheet: too few for a check that means something.")
        }
        if areas < ScanCheck.few {
            return trf("Only %d even areas were found on this sheet: the check says little about the colours in between.", areas)
        }
        return nil
    }

    func forget(_ record: PrintRecord) {
        forgetScan()
        message = nil
        store.setScanCheck(nil, for: record.id)
    }

    // MARK: Measuring

    func measure(_ record: PrintRecord, scan url: URL, settings: AppSettings) async {
        guard !isWorking else { return }
        forgetScan()
        isWorking = true
        message = .init(text: tr("Looking for the sheet in the scan…"), kind: .progress)
        defer { isWorking = false }
        do {
            let image = try await Task.detached(priority: .userInitiated) { try ScanImage.load(url) }.value
            scan = (image, url.lastPathComponent)
            try await measure(record, corners: nil, settings: settings)
        } catch ScanCheckAnalysis.Problem.notFound {
            await askForCorners(.notFound)
        } catch {
            message = .init(text: error.localizedDescription, kind: .error)
        }
    }

    /// The same scan, with the corners of the sheet marked on it (in scan pixels).
    func measure(_ record: PrintRecord, corners: [CGPoint], settings: AppSettings) async {
        guard !isWorking, scan != nil else { return }
        isWorking = true
        message = .init(text: tr("Looking for the sheet in the scan…"), kind: .progress)
        defer { isWorking = false }
        do {
            try await measure(record, corners: corners, settings: settings)
            forgetScan()
        } catch {
            message = .init(text: error.localizedDescription, kind: .error)
        }
    }

    private func askForCorners(_ problem: ScanCheckAnalysis.Problem) async {
        guard let image = scan?.image else { return }
        let picture = await Task.detached(priority: .userInitiated) { image.thumbnail() }.value
        unaligned = picture.map { Unaligned(picture: $0, size: CGSize(width: image.width, height: image.height)) }
        message = .init(text: problem.localizedDescription, kind: .warning)
    }

    func forgetScan() {
        scan = nil
        unaligned = nil
    }

    private func measure(_ record: PrintRecord, corners: [CGPoint]?, settings: AppSettings) async throws {
        guard let check = record.scanCheck, let (image, name) = scan else { return }
        guard let sheet = await sheet(of: record) else { throw PrintRecordStore.StoreError.missingSheet(record.title) }
        // A profile that was chosen and cannot be read is a problem, not a reason to use another one.
        let bookmark = settings.scannerProfileBookmark, profileName = settings.scannerProfileName
        let measurement = try await Task.detached(priority: .userInitiated) {
            let icc = try Bookmarks.withAccess(bookmark) { try Data(contentsOf: $0) }
            if bookmark != nil, icc == nil { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: profileName]) }
            if icc == nil, image.embeddedICC == nil { throw ScanAnalysisError.noScannerProfile }
            let alignment = try ScanCheckAnalysis.align(sheet, in: image, corners: corners)
            return try ScanCheckAnalysis.measure(check, in: image, at: alignment, scannerICC: icc, profileName: profileName,
                                                 scanName: name, byHand: corners != nil)
        }.value
        store.addScanMeasurement(measurement, to: record.id)
        message = measurement.resolution < ChartScanResult.minimumResolution
            ? .init(text: trf("Measured, but the scan has only %d pixels per inch on the print: scan at 300 for a reliable reading.", Int(measurement.resolution)), kind: .warning)
            : .init(text: tr("The print was measured."), kind: .success)
    }
}
