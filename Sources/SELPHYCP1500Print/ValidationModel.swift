import AppKit
import Foundation
import Observation

/// Reads, changes and saves the assistant's session; does the work of each step.
@MainActor
@Observable
final class ValidationModel {
    var data: ValidationSessionData {
        didSet { if data != oldValue { save() } }
    }
    var busy: String?
    var message: String?
    var errorMessage: String?
    /// A problem with the session file (unreadable, or not saved). Unlike `errorMessage` it is
    /// not cleared by the next action: it stays until the problem is solved.
    var storageWarning: String?
    var report: String = ""
    var models: [ChartVariant: ScanSummary] = [:]
    /// What the profile predicts, patch by patch, for the files printed (V0, V1, V2).
    var modelPatches: [ChartVariant: [MeasuredPatch]] = [:]
    /// The conclusions of the session (Report step, REPORT.md, the file for an AI).
    var findings: ValidationFindings?
    /// Chart scans drawn with the marks found and the sampled areas, by sheet code (not saved).
    var alignmentImages: [String: CGImage] = [:]
    /// Printing the sheets from the assistant (ValidationModel+Printing).
    var printingSheets = false
    /// The printed sheets selected to be printed again (Print session step).
    var reprintSelection: Set<String> = []
    var printStatus: String?
    /// *Stop* was pressed while a sheet prints: that sheet is followed to its end, and is the last.
    var stopsAfterSheet = false
    @ObservationIgnored var followTask: Task<PrintMonitor.Progress, Never>?
    @ObservationIgnored var printTask: Task<Void, Never>?
    /// The sheet about to be printed, shown with the Image Optimize setting it needs (a sheet of
    /// the assistant's window); answered by `answerSheetPrompt`.
    var sheetPrompt: SheetPrompt?
    @ObservationIgnored var sheetPromptAnswer: CheckedContinuation<Bool, Never>?
    let printService = PrintService()
    /// Called for every validation sheet that came out, with its copies (the supplies count).
    @ObservationIgnored var sheetPrinted: ((Int) -> Void)?

    /// Files are being written or scans measured, or sheets are printing: the sheets of the session and what they
    /// hold cannot change now, or a code would no longer stand for the sheet that carries it.
    var isOccupied: Bool { printingSheets || busy != nil }

    let settings: AppSettings
    private let storeURL: URL?
    @ObservationIgnored private var saveFailed = false
    /// Set when an unreadable session file could not be set aside: it is never overwritten.
    @ObservationIgnored private var saveBlocked = false

    init(settings: AppSettings, storeURL: URL? = ValidationModel.defaultStoreURL) {
        self.settings = settings
        self.storeURL = storeURL
        var loaded = Self.newSession()
        var warning: String?
        let fresh = storeURL.map { !FileManager.default.fileExists(atPath: $0.path) } ?? true
        if let storeURL, FileManager.default.fileExists(atPath: storeURL.path) {
            do {
                loaded = try JSONDecoder().decode(ValidationSessionData.self, from: Data(contentsOf: storeURL))
            } catch {
                // Never overwrite a session that cannot be read: keep it aside and say so.
                if let kept = Self.keepUnreadable(storeURL) {
                    warning = trf("The saved validation session could not be read, so a new one was started. The old file was kept as “%@”.", kept)
                } else {
                    saveBlocked = true
                    warning = trf("The saved validation session could not be read and could not be set aside, so nothing will be saved until “%@” is moved away.", storeURL.path)
                }
            }
        }
        let renewed = loaded.renewStaleBookmarks()
        let retired = loaded.retireOldPhotoRoles()
        // Sessions saved before a role existed get its verdict too, at the end.
        for role in PhotoRole.allCases where !loaded.visual.contains(where: { $0.photoRole == role.rawValue }) {
            loaded.visual.append(VisualVerdict(photoRole: role.rawValue))
        }
        data = loaded
        storageWarning = warning
        // The scanner profile is remembered between sessions: a session that has one (chosen
        // before it was remembered) gives it to the settings; a new session starts with it.
        if data.scannerProfileBookmark != nil, settings.scannerProfileBookmark == nil {
            settings.rememberScannerProfile(bookmark: data.scannerProfileBookmark, name: data.scannerProfileName)
        } else if fresh, data.scannerProfileBookmark == nil {
            useRememberedScannerProfile()
        }
        if renewed || retired { save() }
    }

    /// A new session: the test pictures of the app are already chosen.
    private static func newSession() -> ValidationSessionData {
        var data = ValidationSessionData()
        data.photos = PhotoSlot.builtInSet
        return data
    }

    /// Starts the session with the scanner profile remembered in the settings, if any.
    private func useRememberedScannerProfile() {
        guard let bookmark = settings.scannerProfileBookmark else { return }
        data.scannerProfileBookmark = bookmark
        data.scannerProfileName = settings.scannerProfileName
        data.scannerProfileDigest = nil
    }

    /// Moves an unreadable session file next to itself under a dated name; returns that name.
    nonisolated static func keepUnreadable(_ url: URL, now: Date = Date()) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = url.deletingPathExtension().lastPathComponent + "-unreadable-" + formatter.string(from: now)
        var target = url.deletingLastPathComponent().appendingPathComponent(base + ".json")
        var counter = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = url.deletingLastPathComponent().appendingPathComponent("\(base)-\(counter).json")
            counter += 1
        }
        if (try? FileManager.default.moveItem(at: url, to: target)) != nil { return target.lastPathComponent }
        // Cannot move it (permissions): a copy is enough, the original is then replaced safely.
        if (try? FileManager.default.copyItem(at: url, to: target)) != nil { return target.lastPathComponent }
        return nil
    }

    nonisolated static var defaultStoreURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("SELPHY CP1500 Print", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("validation-session.json")
    }

    private func save() {
        guard let storeURL, !saveBlocked else { return }
        do {
            try JSONEncoder().encode(data).write(to: storeURL, options: .atomic)
            if saveFailed {
                saveFailed = false
                storageWarning = nil
            }
        } catch {
            saveFailed = true
            storageWarning = trf("The validation session could not be saved: %@", error.localizedDescription)
        }
    }

    func reset() {
        guard !isOccupied else { return }
        scannerProfileCheck = nil
        data = Self.newSession()
        data.visual = PhotoRole.allCases.map { VisualVerdict(photoRole: $0.rawValue) }
        useRememberedScannerProfile()
        report = ""
        models = [:]
        modelPatches = [:]
        findings = nil
        alignmentImages = [:]
        reprintSelection = []
        message = nil
        errorMessage = nil
        if !saveFailed { storageWarning = nil }
    }

    private func printerProfile() throws -> Data {
        guard let data = try settings.readProfile() else {
            throw ColorCorrectionService.CorrectionError.profileLoad(tr("Choose the printer ICC profile in Settings first."))
        }
        return data
    }

    // MARK: Steps

    func isDone(_ step: ValidationStep, profileChosen: Bool) -> Bool {
        let d = data
        switch step {
        case .intro: return profileChosen
        case .reference: return true
        case .scannerCheck: return d.scannerCheck != nil
        case .files: return d.exportedAt != nil
        case .printing:
            // Every sheet printed, all on the same paper.
            return !d.plan.isEmpty && d.plan.allSatisfy { d.printed[$0.code] != nil } && !hasMixedPapers
        case .scannerAgain: return d.againCheck != nil
        case .scans:
            let charts = d.plan.filter { $0.chartVariant != nil }
            return !charts.isEmpty && charts.allSatisfy { d.scans[$0.code]?.result != nil }
        case .visual: return d.visual.contains { $0.choice != .notJudged }
        case .report: return false
        }
    }

    /// Where a saved session goes on: the first step of the mode that is not done yet.
    func resumeStep(profileChosen: Bool) -> ValidationStep {
        ValidationStep.allCases.first { $0.isVisible(in: data.mode) && !isDone($0, profileChosen: profileChosen) } ?? .report
    }

    // MARK: Reference

    func importReference(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let text = ReferenceImport.text(from: try Data(contentsOf: url))
            let set = try ReferenceImport.parse(text, name: url.lastPathComponent)
            data.importedReference = set
            data.referenceID = set.id
            data.clearCheckerResults()
            errorMessage = nil
            message = trf("Imported %d patches from %@.", set.patches.count, url.lastPathComponent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Photos and plan

    /// With or without a scanner. The two ways print different sheets: a print order whose files are not written
    /// yet is made again; files already written stay as they are, and the session goes on with them.
    func setMode(_ mode: ValidationMode) {
        guard !isOccupied, mode != data.mode else { return }
        data.mode = mode
        if data.exportedAt == nil { data.plan = [] }
    }

    /// The chart sheets of the session: those of the print order once its files are written, else those the way of
    /// judging the prints asks for.
    var chartVariants: [ChartVariant] {
        let planned = Set(data.plan.compactMap(\.chartVariant))
        if data.exportedAt != nil, !planned.isEmpty { return ChartVariant.allCases.filter(planned.contains) }
        return data.mode == .scanner ? ChartVariant.allCases : [.v0, .v1]
    }

    func setPhoto(_ url: URL?, for role: PhotoRole) {
        guard !isOccupied else { return }
        data.photos.removeAll { $0.role == role }
        if let url, let bookmark = try? Bookmarks.make(url) {
            data.photos.append(PhotoSlot(role: role, name: url.lastPathComponent, bookmark: bookmark))
        }
        data.plan = []
        data.exportedAt = nil
        data.printed = [:]
        data.acceptedPaper = nil
    }

    /// Fills the five photographs with the test pictures that come with the app.
    func useBuiltInPhotos() {
        guard BuiltInTestPhotos.available, !isOccupied else { return }
        data.photos = PhotoSlot.builtInSet
        data.plan = []
        data.exportedAt = nil
        data.printed = [:]
        data.acceptedPaper = nil
    }

    func makePlan() {
        guard !isOccupied else { return }
        let roles = PhotoRole.allCases.filter { role in data.photos.contains { $0.role == role } }
        data.plan = ValidationPlan.make(mode: data.mode, photos: roles)
        data.exportedAt = nil
        data.scans = [:]
        data.printed = [:]
        data.acceptedPaper = nil
    }

    /// Writes the files to print, named by code, plus the print order and the key.
    func exportPrintSet(to folder: URL) async {
        guard !isOccupied else { return }
        if data.plan.isEmpty { makePlan() }
        busy = tr("Preparing the files to print…")
        defer { busy = nil }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        do {
            let profileURL = try settings.resolveProfileURL()
            guard let profileURL else { throw ColorCorrectionService.CorrectionError.profileLoad(tr("Choose the printer ICC profile in Settings first.")) }
            let digest = ContentDigest.of(try printerProfile())
            let plan = data.plan
            let photos = data.photos
            let target = try await Task.detached(priority: .userInitiated) {
                try Self.writePrintSet(plan: plan, photos: photos, folder: folder, profileURL: profileURL)
            }.value
            data.exportFolderName = target.path
            data.exportFolderBookmark = try? Bookmarks.make(folder)
            data.exportedAt = Date()
            recordPrinterProfile(digest)
            data.printerProfileName = settings.activeProfileName
            // New files: none of them is printed yet.
            data.printed = [:]
            data.acceptedPaper = nil
            errorMessage = nil
            message = trf("%d files written to %@.", plan.count, target.lastPathComponent)
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The profile the sheets are made with, for the report. Scans of sheets made with another one are not those of
    /// the sheets to print now, though the codes are the same.
    func recordPrinterProfile(_ digest: Data) {
        if let earlier = data.printerProfileDigest, earlier != digest {
            data.scans = [:]
            alignmentImages = [:]
        }
        data.printerProfileDigest = digest
    }

    // MARK: Scanner check

    /// The scanner profile of this session; a profile chosen here is also remembered for the next
    /// sessions (removing it here leaves the remembered one alone).
    func setScannerProfile(_ url: URL?) {
        data.scannerProfileName = url?.lastPathComponent
        data.scannerProfileBookmark = url.flatMap { try? Bookmarks.make($0) }
        data.scannerProfileDigest = nil
        data.clearCheckerResults()
        for code in data.scans.keys { data.scans[code]?.result = nil }
        if url != nil, let bookmark = data.scannerProfileBookmark {
            settings.rememberScannerProfile(bookmark: bookmark, name: data.scannerProfileName)
        }
        scannerProfileCheck = (try? scannerICC()).map(ScannerProfileCheck.inspect)
    }

    /// The bytes of the session's scanner profile, nil when none is chosen; their SHA-256 is kept for the
    /// report, so that it names the very profile the measurements used. A profile chosen that can no longer be
    /// read is an error: the one embedded in the scan would be used in its place, under its name.
    private func scannerICC() throws -> Data? {
        guard data.scannerProfileBookmark != nil || data.scannerProfileName != nil else { return nil }
        guard let icc = try? Bookmarks.withAccess(data.scannerProfileBookmark, { try Data(contentsOf: $0) }) else {
            throw ValidationProblem.scannerProfileUnreadable(data.scannerProfileName ?? "")
        }
        let digest = ContentDigest.of(icc)
        if data.scannerProfileDigest != digest { data.scannerProfileDigest = digest }
        return icc
    }

    /// What the chosen scanner profile says about itself (nil without a profile).
    var scannerProfileCheck: ScannerProfileCheck?

    /// Inspects the chosen scanner profile again (when the assistant opens).
    func inspectScannerProfile() async {
        guard let icc = try? scannerICC() else { scannerProfileCheck = nil; return }
        scannerProfileCheck = await Task.detached(priority: .utility) { ScannerProfileCheck.inspect(icc) }.value
    }

    func setColorCheckerScan(_ url: URL, slot: ColorCheckerSlot = .first) {
        data.setCheckerScan(name: url.lastPathComponent, bookmark: try? Bookmarks.make(url), slot)
    }

    func loadColorCheckerScan(slot: ColorCheckerSlot = .first) async -> ScanImage? {
        guard let bookmark = data.checkerScanBookmark(slot) else { return nil }
        let loaded: ScanImage? = await Task.detached(priority: .userInitiated) { () -> ScanImage? in
            guard let image = try? Bookmarks.withAccess(bookmark, { try ScanImage.load($0) }) else { return nil }
            return image
        }.value
        return loaded
    }

    func runScannerCheck(scan: ScanImage, slot: ColorCheckerSlot = .first) async {
        guard data.corners(slot).count == 4, busy == nil else { return }
        busy = tr("Measuring the ColorChecker…")
        defer { busy = nil }
        let points = data.corners(slot), bookmark = data.checkerScanBookmark(slot), profile = data.scannerProfileBookmark
        let corners = points.map { CGPoint(x: $0[0], y: $0[1]) }
        let reference = data.reference
        /// Another scan, point, reference or profile chosen in the meantime: this result belongs to none of them.
        func isCurrent() -> Bool {
            data.corners(slot) == points && data.checkerScanBookmark(slot) == bookmark && data.reference == reference
                && data.scannerProfileBookmark == profile
        }
        do {
            let icc = try scannerICC()
            let result = try await Task.detached(priority: .userInitiated) {
                try ScannerCheck.check(scan, corners: corners, reference: reference, scannerICC: icc)
            }.value
            guard isCurrent() else { return }
            data.setCheck(result, slot)
            errorMessage = nil
        } catch {
            guard isCurrent() else { return }
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Chart scans

    func setScan(_ url: URL, code: String) {
        guard let bookmark = try? Bookmarks.make(url) else { return }
        data.scans[code] = ScanEntry(name: url.lastPathComponent, bookmark: bookmark)
        alignmentImages[code] = nil
    }

    /// Picks up the scans named after their code (P05.tif, P05-scan.tiff, ...) in a folder.
    func matchScans(in folder: URL) -> Int {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var matched = 0
        for item in data.plan where item.chartVariant != nil {
            if let file = Self.scan(of: item.code, among: files) {
                setScan(file, code: item.code)
                matched += 1
            }
        }
        return matched
    }

    /// The scan of a sheet among the files of a folder. With several, the one named by the code alone, or else the
    /// first by name: the folder lists them in no order, and an old scan could have taken the place of the good one.
    nonisolated static func scan(of code: String, among files: [URL]) -> URL? {
        let scans = files.filter { scanExtensions.contains($0.pathExtension.lowercased()) && name($0, matches: code) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return scans.first { $0.deletingPathExtension().lastPathComponent.uppercased() == code.uppercased() } ?? scans.first
    }

    /// The file types a scan can be saved as (16-bit TIFF or PNG).
    nonisolated static let scanExtensions: Set<String> = ["tif", "tiff", "png"]

    /// "P05.tif", "P05 scan.tif", "p05-600dpi.tiff" match P05; "P050.tif" does not.
    nonisolated static func name(_ url: URL, matches code: String) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent.uppercased()
        let code = code.uppercased()
        guard stem.hasPrefix(code) else { return false }
        guard let next = stem.dropFirst(code.count).first else { return true }
        return !next.isNumber
    }

    func analyseScans() async {
        guard busy == nil else { return }
        let items = data.plan.filter { $0.chartVariant != nil && data.scans[$0.code] != nil }
        guard !items.isEmpty else { return }
        let icc: Data?
        do {
            icc = try scannerICC()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        alignmentImages = [:]
        let profile = data.scannerProfileBookmark
        for (index, item) in items.enumerated() {
            busy = trf("Analysing scan %d of %d…", index + 1, items.count)
            // Another profile chosen in the meantime: what is left would be measured with the old one.
            guard data.scannerProfileBookmark == profile else { break }
            guard var entry = data.scans[item.code], let variant = item.chartVariant else { continue }
            let bookmark = entry.bookmark
            let name = entry.name
            do {
                let analysed: (ChartScanResult, ScanFileInfo)? = try await Task.detached(priority: .userInitiated) {
                    try Bookmarks.withAccess(bookmark) { url in
                        let scan = try ScanImage.load(url)
                        return (try ChartScanAnalysis.analyse(scan, scannerICC: icc, label: variant.rawValue, scanName: name), scan.info)
                    }
                }.value
                let result = analysed?.0
                entry.result = result
                entry.info = analysed?.1
                entry.error = result == nil ? tr("The scan file can no longer be opened: choose it again.") : nil
            } catch {
                entry.result = nil
                entry.error = error.localizedDescription
            }
            // Another scan chosen for this sheet while its old one was measured keeps its place.
            guard data.scannerProfileBookmark == profile, data.scans[item.code]?.bookmark == bookmark else { continue }
            data.scans[item.code] = entry
        }
        busy = nil
        await updateReport()
    }

    /// Draws the scan of a chart with the marks found and the sampled areas (Chart scans step).
    func showAlignment(_ code: String) async {
        guard busy == nil, let entry = data.scans[code], let result = entry.result else { return }
        busy = tr("Drawing the alignment…")
        let bookmark = entry.bookmark
        let made = await Task.detached(priority: .userInitiated) { () -> AlignmentImage? in
            (try? Bookmarks.withAccess(bookmark) { url in
                ChartScanAnalysis.alignmentImage(try ScanImage.load(url), result: result).map(AlignmentImage.init)
            }) ?? nil
        }.value
        busy = nil
        // Another scan chosen in the meantime: this drawing is not its own.
        guard data.scans[code]?.bookmark == bookmark, data.scans[code]?.result == result else { return }
        if let made {
            alignmentImages[code] = made.image
            errorMessage = nil
        } else {
            errorMessage = tr("The scan file can no longer be opened: choose it again.")
        }
    }

    // MARK: Report

    func updateReport() async {
        let results = data.chartResults
        var patches: [ChartVariant: [MeasuredPatch]] = [:]
        var models: [ChartVariant: ScanSummary] = [:]
        // Only with the profile the sheets were made with: another one predicts other prints.
        if !results.isEmpty, let printer = try? printerProfile(), Self.madeSheets(printer, digest: data.printerProfileDigest) {
            for variant in Set(results.keys.map(\.modelVariant)) {
                patches[variant] = try? ValidationReport.modelPatches(printerICC: printer, variant: variant)
            }
            for variant in results.keys {
                if let predicted = patches[variant.modelVariant] { models[variant] = .make(predicted) }
            }
        }
        self.models = models
        modelPatches = patches
        let judged = data.visual.filter { $0.choice != .notJudged || !$0.notes.isEmpty }
        findings = results.isEmpty ? nil : ValidationFindings.make(results: results, models: modelPatches,
                                                                   scannerCheck: data.againCheck ?? data.scannerCheck, visual: judged)
        report = ValidationReport.markdown(results: results, models: models, scannerCheck: data.scannerCheck,
                                           againCheck: data.againCheck, scanDifferences: data.scanDifferences(in: .report),
                                           visual: data.visual.filter { $0.choice != .notJudged || !$0.notes.isEmpty },
                                           record: data.record,
                                           scannerProfile: data.scannerProfileName.map { ($0, data.scannerProfileDigest) },
                                           paper: paperForReport, findings: findings)
    }

    /// Whether the sheets were made with this printer profile (sessions of earlier versions do not say: taken as such).
    nonisolated static func madeSheets(_ profile: Data, digest: Data?) -> Bool {
        digest.map { $0 == ContentDigest.of(profile) } ?? true
    }

    /// The file for an AI: everything needed to interpret the session, in one Markdown file.
    var aiReport: String? {
        guard let findings else { return nil }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development build"
        return ValidationAIExport.markdown(session: data, models: modelPatches, findings: findings,
                                          context: .init(appVersion: version, date: Date(),
                                                         printerProfileName: data.printerProfileName ?? settings.activeProfileName, paper: paperForReport))
    }

    /// Saves the file for an AI where the user chooses.
    func saveAIReport(to url: URL) async {
        await updateReport()
        guard let text = aiReport else { return }
        do {
            try url.withSecurityScope { try text.write(to: $0, atomically: true, encoding: .utf8) }
            message = trf("Saved %@.", url.lastPathComponent)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// REPORT.md and the per-variant results in the Python tools' format.
    func exportReport(to folder: URL) async {
        await updateReport()
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        do {
            let target = uniqueFolder(in: folder, name: "SELPHY validation results")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try report.write(to: target.appendingPathComponent("REPORT.md"), atomically: true, encoding: .utf8)
            if let ai = aiReport {
                try ai.write(to: target.appendingPathComponent(ValidationAIExport.fileName), atomically: true, encoding: .utf8)
            }
            for (variant, result) in data.chartResults {
                try ValidationReport.pythonJSON(result).write(to: target.appendingPathComponent("results_\(variant.rawValue).json"))
                try ValidationReport.csv(result).write(to: target.appendingPathComponent("results_\(variant.rawValue).csv"), atomically: true, encoding: .utf8)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let check = data.scannerCheck {
                try encoder.encode(check).write(to: target.appendingPathComponent("scanner_check.json"))
            }
            if let check = data.againCheck {
                try encoder.encode(check).write(to: target.appendingPathComponent("scanner_check_measuring_day.json"))
            }
            if !data.plan.isEmpty {
                try ValidationPlan.keyCSV(data.plan).write(to: target.appendingPathComponent("run-plan.csv"), atomically: true, encoding: .utf8)
            }
            message = trf("Report written to %@.", target.lastPathComponent)
            errorMessage = nil
            NSWorkspace.shared.activateFileViewerSelecting([target.appendingPathComponent("REPORT.md")])
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Why a step of the assistant cannot go on.
enum ValidationProblem: LocalizedError, Equatable {
    case scannerProfileUnreadable(String)
    case photoMissing(String)

    var errorDescription: String? {
        switch self {
        case .scannerProfileUnreadable(let name):
            trf("The scanner profile “%@” can no longer be read, so nothing was measured: choose it again, or remove it to use the profile embedded in the scans.", name)
        case .photoMissing(let name):
            trf("The photograph “%@” can no longer be found, so the files were not written: choose it again, or leave it out.", name)
        }
    }
}

/// A drawn image handed from a background task to the main actor (immutable once made).
struct AlignmentImage: @unchecked Sendable {
    let image: CGImage
}
