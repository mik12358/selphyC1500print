import CoreGraphics
import Foundation
import XCTest
@testable import SELPHYCP1500Print

/// The assistant never measures with another profile than the one it names, never gives a scan the result of
/// another, and never lets a code stand for another sheet than the one that carries it.
@MainActor
final class ValidationRobustnessTests: XCTestCase {
    private func model() throws -> ValidationModel {
        let suite = "selphy-validation-robust-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return ValidationModel(settings: AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))), storeURL: nil)
    }

    private func grey(width: Int = 60, height: Int = 40) -> ScanImage {
        ScanImage(width: width, height: height, rgb16: [UInt16](repeating: 30_000, count: width * height * 3), embeddedICC: nil, profileName: nil)
    }

    private func setCorners(_ model: ValidationModel, width: Double = 60, height: Double = 40) {
        model.data.setCorners([[width * 0.2, height * 0.2], [width * 0.8, height * 0.2], [width * 0.2, height * 0.8], [width * 0.8, height * 0.8]], .first)
    }

    // MARK: The scanner profile

    func testAScannerProfileThatCannotBeReadIsNotReplacedByAnother() async throws {
        let model = try model()
        setCorners(model)
        await model.runScannerCheck(scan: grey())
        XCTAssertEqual(model.data.scannerCheck?.profileUsed, "sRGB", "none chosen: what the scan has")

        setCorners(model)
        model.data.scannerProfileName = "gone.icc"
        model.data.scannerProfileBookmark = Data([1])
        await model.runScannerCheck(scan: grey())
        XCTAssertNil(model.data.scannerCheck)
        XCTAssertEqual(model.errorMessage, ValidationProblem.scannerProfileUnreadable("gone.icc").errorDescription)
        XCTAssertNil(model.busy)

        model.errorMessage = nil
        model.makePlan()
        let code = try XCTUnwrap(model.data.plan.first { $0.chartVariant != nil }?.code)
        model.data.scans[code] = ScanEntry(name: "P01.tif", bookmark: Data([2]))
        await model.analyseScans()
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNil(model.data.scans[code]?.error, "the scan is not to blame")
    }

    func testTheProfileUsedIsTheSameInEveryLanguage() throws {
        func check(_ name: String, other: String? = nil) -> ScannerCheckResult {
            ScannerCheckResult(referenceID: "x", referenceTitle: "x", corners: [], measuredLab: [[50, 0, 0]], referenceLab: [[50, 0, 0]],
                               de00: [0], summary: DeltaStats([0]), profileUsed: name, alternativeProfile: other)
        }
        for language in AppLanguage.allCases {
            for key in ["scanner profile", "embedded profile", "sRGB"] {
                let saved = check(language.table?[key] ?? key, other: language.table?["embedded profile"])
                XCTAssertEqual(saved.withProfileKeys.profileUsed, key, language.rawValue)
                XCTAssertEqual(saved.withProfileKeys.alternativeProfile, language == .english ? nil : "embedded profile")
            }
        }
        XCTAssertEqual(check("something else").withProfileKeys.profileUsed, "something else")
        // A session saved in Italian, measured again in English.
        var data = ValidationSessionData()
        data.scannerCheck = check("profilo dello scanner")
        data.againCheck = check("scanner profile")
        let read = try JSONDecoder().decode(ValidationSessionData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(read.recheckComparison?.sameProfile, true)
    }

    // MARK: What changes while it works

    func testAResultIsNotGivenToOtherPoints() async throws {
        let model = try model()
        setCorners(model, width: 3000, height: 2000)
        let scan = grey(width: 3000, height: 2000)
        let measuring = Task { await model.runScannerCheck(scan: scan) }
        while model.busy == nil { await Task.yield() }
        model.data.setCorners([], .first)
        await measuring.value
        XCTAssertNil(model.data.scannerCheck)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.busy)
    }

    func testTheSheetsDoNotChangeWhileTheyPrint() throws {
        let model = try model()
        model.makePlan()
        model.data.exportedAt = Date()
        let before = model.data
        model.printingSheets = true
        model.makePlan()
        model.useBuiltInPhotos()
        model.setPhoto(nil, for: .market)
        model.setMode(.visual)
        model.reset()
        XCTAssertEqual(model.data, before)
        model.printingSheets = false
        model.busy = "writing"
        model.makePlan()
        XCTAssertEqual(model.data, before)
        model.busy = nil
        model.reset()
        XCTAssertTrue(model.data.plan.isEmpty)
    }

    func testTheSheetsAnnouncedAreThoseOfThePrintOrder() throws {
        let model = try model()
        XCTAssertEqual(model.chartVariants, ChartVariant.allCases)
        model.makePlan()
        model.setMode(.visual)
        XCTAssertTrue(model.data.plan.isEmpty, "nothing written yet: the order is made again")
        XCTAssertEqual(model.chartVariants, [.v0, .v1])
        model.makePlan()
        model.data.exportedAt = Date()
        let plan = model.data.plan
        model.setMode(.scanner)
        XCTAssertEqual(model.data.plan, plan, "files already written are kept")
        XCTAssertEqual(model.chartVariants, [.v0, .v1], "and counted as they are")
    }

    // MARK: Scans of sheets that are no longer the ones measured

    func testASheetPrintedAgainForgetsItsScan() throws {
        let model = try model()
        for code in ["P01", "P02"] { model.data.scans[code] = ScanEntry(name: code + ".tif", bookmark: Data([1])) }
        var counted = 0
        model.sheetPrinted = { counted += $0 }
        model.markPrinted("P01", sheet: PrintService.SentSheet(file: URL(fileURLWithPath: "/x/P01.png"), title: "P01", printer: "Canon SELPHY CP1500",
                                                               paper: PrinterSetup.borderlessPostcard, sentAt: Date()))
        XCTAssertEqual(Set(model.data.scans.keys), ["P02"])
        XCTAssertNotNil(model.data.printed["P01"])
        XCTAssertEqual(counted, 1)
    }

    func testFilesMadeWithAnotherPrinterProfileForgetTheEarlierScans() throws {
        let model = try model()
        model.data.scans["P01"] = ScanEntry(name: "P01.tif", bookmark: Data([1]))
        model.recordPrinterProfile(Data([1]))
        XCTAssertEqual(model.data.scans.count, 1, "a session of an earlier version does not say which profile it used")
        model.recordPrinterProfile(Data([1]))
        XCTAssertEqual(model.data.scans.count, 1, "the same profile")
        model.recordPrinterProfile(Data([2]))
        XCTAssertEqual(model.data.scans, [:])
        XCTAssertEqual(model.data.printerProfileDigest, Data([2]))
    }

    // MARK: The files to print

    func testAPhotographThatIsGoneIsReportedAndLeavesNoFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-gone-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = [PlanItem(code: "P01", content: .photoPair(.market, correctedFirst: true))]
        let photos = [PhotoSlot(role: .market, name: "stall.jpg", bookmark: Data([1]))]
        XCTAssertThrowsError(try ValidationModel.writePrintSet(plan: plan, photos: photos, folder: folder, profileURL: folder)) {
            XCTAssertEqual($0 as? ValidationProblem, .photoMissing("stall.jpg"))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "no folder with some of the sheets")
    }

    // MARK: Report

    func testTheFurthestPatchesAreTakenAmongThoseThatCount() {
        func patch(_ id: Int, group: String = "grey") -> MeasuredPatch {
            MeasuredPatch(id: "\(id)", group: group, name: "\(id)", srgb: [0, 0, 0], intendedLab: [Double(id), 0, 0], measuredLab: [0, 0, 0], de00: Double(20 - id))
        }
        let patches = (0..<12).map { patch($0) } + [patch(-5, group: "uniformity")]
        let result = ChartScanResult(label: "V0", scan: "x", paperWhiteLab: [], patches: patches, summary: .make(patches), marks: [])
        XCTAssertEqual(result.worstPatches(5).map(\.id), ["0", "1", "2", "3", "4"])
        XCTAssertEqual(result.worstPatches(5, where: { $0.intendedLab[0] >= 3 }).map(\.id), ["3", "4", "5", "6", "7"])
    }

    // MARK: Files moved, scans kept beside others, another profile

    func testTheExportedFolderIsFoundAfterItsParentIsMoved() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("selphy-moved-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let before = base.appendingPathComponent("Prints"), after = base.appendingPathComponent("Prints 2026")
        let exported = before.appendingPathComponent("SELPHY validation 2026-12-29")
        try fm.createDirectory(at: exported, withIntermediateDirectories: true)
        try Data([1]).write(to: exported.appendingPathComponent("P01.png"))
        XCTAssertNotNil(ValidationModel.sheetFile(code: "P01", in: ValidationModel.exportedFolder(exported.path, in: before)))
        try fm.moveItem(at: before, to: after)
        XCTAssertNotNil(ValidationModel.sheetFile(code: "P01", in: ValidationModel.exportedFolder(exported.path, in: after)))
    }

    func testTheScanNamedByItsCodeAloneIsPreferred() {
        func scan(_ names: [String]) -> String? {
            ValidationModel.scan(of: "P05", among: names.map { URL(fileURLWithPath: "/scans/\($0)") })?.lastPathComponent
        }
        let names = ["P05 old.tif", "p05.tiff", "P05-first.tif", "P050.tif", "P05.txt"]
        XCTAssertEqual(scan(names), "p05.tiff")
        XCTAssertEqual(scan(names.reversed()), "p05.tiff")
        XCTAssertEqual(scan(["P05 scan 10.tif", "P05 scan 2.tif"]), "P05 scan 2.tif")
        XCTAssertEqual(scan(["P05 scan 2.tif", "P05 scan 10.tif"]), "P05 scan 2.tif")
        XCTAssertNil(scan(["P050.tif", "P06.tif"]))
    }

    func testAnotherPrinterProfileDoesNotPredictTheSheets() async throws {
        let suite = "selphy-validation-robust-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let builtIn = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(BuiltInProfile.fileName)
        let model = ValidationModel(settings: AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), builtInProfile: builtIn),
                                    storeURL: nil)
        let profile = try XCTUnwrap(model.settings.readProfile())
        let patches = try ValidationReport.modelPatches(printerICC: profile, variant: .v0)
        model.makePlan()
        let code = try XCTUnwrap(model.data.plan.first { $0.chartVariant == .v0 }?.code)
        model.data.scans[code] = ScanEntry(name: "\(code).tif", bookmark: Data(), result: ChartScanResult(
            label: "V0", scan: "\(code).tif", paperWhiteLab: [95, 0, 0], patches: patches, summary: .make(patches), marks: []))

        await model.updateReport()
        XCTAssertNotNil(model.models[.v0], "a session of an earlier version does not say which profile")
        model.data.printerProfileDigest = ContentDigest.of(profile)
        await model.updateReport()
        XCTAssertNotNil(model.models[.v0])
        XCTAssertFalse(model.report.contains("prediction is not shown"))

        model.data.printerProfileDigest = ContentDigest.of(Data([1]))
        await model.updateReport()
        XCTAssertTrue(model.models.isEmpty)
        XCTAssertTrue(model.modelPatches.isEmpty)
        XCTAssertTrue(try XCTUnwrap(model.findings).modelOffsets.isEmpty)
        XCTAssertTrue(model.report.contains("prediction is not shown"))
        model.reset()
        XCTAssertNil(model.findings)
    }

    // MARK: Statistics

    func testAPhotoThatCannotBeReadIsNotComputedForEver() async throws {
        let profile = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/scanner-shaper.icc"))
        let statistics = StatisticsModel(store: AnalysisStore())
        let gone = URL(fileURLWithPath: "/nowhere/\(UUID().uuidString).jpg")
        await statistics.loadScope(photo: gone, printerICC: profile, profileDigest: ContentDigest.of(profile), intent: .perceptual,
                                   blackPointCompensation: false, axis: .width)
        XCTAssertNil(statistics.scope)
        XCTAssertNotNil(statistics.scopeError)
        await statistics.loadIntents(photo: gone, printerICC: profile, profileDigest: ContentDigest.of(profile), blackPointCompensation: false)
        XCTAssertTrue(statistics.intentResults.isEmpty)
        XCTAssertNotNil(statistics.intentsError)
        await statistics.loadScope(photo: nil, printerICC: profile, profileDigest: ContentDigest.of(profile), intent: .perceptual,
                                   blackPointCompensation: false, axis: .width)
        XCTAssertNil(statistics.scopeError)
    }

    // MARK: Frames

    /// What a frame writes is what it declares: the views read a date only for the frames that declare it.
    func testTheGalleryMatDeclaresTheYearItWrites() {
        XCTAssertTrue(SheetStyle.mat.usesCaption)
        XCTAssertTrue(SheetStyle.mat.usesDate)
    }
}
