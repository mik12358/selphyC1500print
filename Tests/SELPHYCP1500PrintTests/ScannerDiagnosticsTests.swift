import CoreGraphics
import XCTest
@testable import SELPHYCP1500Print

/// The checks of the scanner chain: how the scan files were saved, what the ColorChecker says
/// about the settings, whether the scanner profile reproduces its own patches, and the
/// ColorChecker scanned again on measuring day.
final class ScannerDiagnosticsTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    }

    private var classic: ReferenceSet { ReferenceSet.builtIn(id: ReferenceSet.defaultID)! }

    private func result(measured: [[Double]], scanInfo: ScanFileInfo? = nil, clipped: [Int]? = [], profile: String = "scanner profile") -> ScannerCheckResult {
        let reference = classic.patches.map(\.lab)
        let de = zip(measured, reference).map { LabMath.deltaE00($0, $1) }
        return ScannerCheckResult(referenceID: classic.id, referenceTitle: classic.title, corners: [], measuredLab: measured,
                                  referenceLab: reference, de00: de, summary: DeltaStats(de), profileUsed: profile,
                                  scanInfo: scanInfo, clippedPatches: clipped, readAsSRGB: false)
    }

    // MARK: Scan files

    func testScanFilesSavedDifferentlyAreNamed() {
        let icc = Data("profile one".utf8)
        let base = ScanFileInfo(bitsPerComponent: 16, dpi: 300, profileName: "ProPhoto RGB", embeddedICC: icc)
        XCTAssertEqual(base.differences(from: base), [])
        // VueScan writes the resolution of its "printed size": a ColorChecker and a print scanned
        // alike at 300 dpi were read as 287 and 141 dpi (owner, 2026-12-07). Never a difference.
        XCTAssertEqual(ScanFileInfo(bitsPerComponent: 16, dpi: 141, profileName: "ProPhoto RGB", embeddedICC: icc)
            .differences(from: ScanFileInfo(bitsPerComponent: 16, dpi: 287, profileName: "ProPhoto RGB", embeddedICC: icc)), [],
                       "the resolution written in the file is not compared")
        let other = ScanFileInfo(bitsPerComponent: 8, dpi: 600, profileName: "Adobe RGB (1998)", embeddedICC: Data("profile two".utf8))
        XCTAssertEqual(other.differences(from: base).count, 2)
        XCTAssertTrue(other.differences(from: base)[0].contains("8"))
        let renamedTwin = ScanFileInfo(bitsPerComponent: 16, dpi: 300, profileName: "ProPhoto RGB", embeddedICC: Data("changed".utf8))
        XCTAssertEqual(renamedTwin.differences(from: base), [tr("another embedded profile with the same name")])
        let untagged = ScanFileInfo(bitsPerComponent: 16, dpi: 300, profileName: nil, embeddedICC: nil)
        XCTAssertEqual(untagged.differences(from: base).count, 1)
        XCTAssertNil(untagged.profileDigest)
    }

    // MARK: Diagnosis

    /// The owner's first ColorChecker scan (2026-11-28): VueScan applying a matrix-only profile
    /// made on gamma-encoded data, output ProPhoto RGB. dE00 mean 8.95.
    private let firstScanOfTheOwner: [[Double]] = [
        [36.3, 12.7, 21.3], [60.2, 21.2, 30.5], [39.7, 0.9, -32.1], [43.1, -12.6, 24.3], [43.9, 18.3, -33.5], [65.1, -27.0, -2.0],
        [60.8, 26.9, 104.8], [19.1, 35.4, -71.8], [45.6, 52.3, 39.2], [23.7, 34.3, -23.8], [72.0, -22.5, 62.4], [71.3, 9.0, 116.8],
        [3.1, 45.0, -86.6], [54.9, -30.3, 32.0], [39.9, 58.0, 68.7], [81.6, -1.0, 118.2], [42.1, 65.6, -10.7], [39.4, -16.4, -41.9],
        [86.2, -0.3, 1.1], [73.0, 0.0, -0.6], [60.0, -0.4, -1.4], [45.3, 0.0, -1.0], [32.1, 0.0, -3.2], [17.6, 0.8, -1.3],
    ]

    func testTheOwnersFirstScanPointsAtTheToneCurveAndTheSaturation() throws {
        let check = result(measured: firstScanOfTheOwner)
        XCTAssertEqual(check.summary.mean, 8.95, accuracy: 0.05, "the same scan as measured by the app")
        let findings = check.diagnosis(patchNames: classic.patches.map(\.name))
        let problems = findings.filter(\.isProblem).map(\.text)
        XCTAssertEqual(problems.count, 2, "\(problems)")
        XCTAssertTrue(problems[0].hasPrefix("White L* 86.2 instead of 96."), problems[0])
        XCTAssertTrue(problems[1].contains("more saturated"), problems[1])
        XCTAssertGreaterThan(try XCTUnwrap(check.chromaRatio), 1.3)
        // The greys themselves were neutral: the colour balance was not the cause.
        XCTAssertTrue(findings.contains { !$0.isProblem && $0.text.hasPrefix("The greys are neutral") })
        XCTAssertTrue(findings.first?.isProblem == true, "problems are listed first")
    }

    func testAGoodScanHasNoProblems() {
        let measured = classic.patches.map { [$0.lab[0] + 0.8, $0.lab[1] * 1.03, $0.lab[2] * 0.98 - 0.3] }
        let findings = result(measured: measured).diagnosis(patchNames: classic.patches.map(\.name))
        XCTAssertFalse(findings.contains(where: \.isProblem), "\(findings)")
        XCTAssertEqual(findings.count, 3, "greys, tone and saturation are reported as right")
    }

    func testACastAnEightBitFileAndClippedPatchesAreProblems() {
        let measured = classic.patches.map { [$0.lab[0], $0.lab[1] + 2.5, $0.lab[2] - 2] }
        let info = ScanFileInfo(bitsPerComponent: 8, dpi: 300, profileName: "sRGB", embeddedICC: Data([1]))
        let findings = result(measured: measured, scanInfo: info, clipped: [12, 13]).diagnosis(patchNames: classic.patches.map(\.name))
        let problems = findings.filter(\.isProblem).map(\.text)
        XCTAssertTrue(problems.contains { $0.contains("8 bits per channel") }, "\(problems)")
        XCTAssertTrue(problems.contains { $0.contains("2 patches (blue, green)") }, "\(problems)")
        XCTAssertTrue(problems.contains { $0.hasPrefix("The greys have a colour cast (a* +2.5, b* -2.0)") }, "\(problems)")
    }

    // MARK: Scanner profile

    func testAProfileThatReproducesItsOwnPatchesPasses() throws {
        let check = ScannerProfileCheck.inspect(try Data(contentsOf: fixtures.appendingPathComponent("scanner-shaper.icc")))
        let fit = try XCTUnwrap(check.selfFit, "the profile's own measurements are read from its targ tag")
        XCTAssertEqual(fit.n, 24)
        XCTAssertLessThan(fit.mean, 1)
        XCTAssertFalse(check.identityCurves)
        XCTAssertFalse(check.isSuspicious)
    }

    func testAMatrixOnlyProfileOnGammaEncodedDataIsCaught() throws {
        let check = ScannerProfileCheck.inspect(try Data(contentsOf: fixtures.appendingPathComponent("scanner-matrix-only.icc")))
        let fit = try XCTUnwrap(check.selfFit)
        XCTAssertGreaterThan(fit.mean, ScannerProfileCheck.suspiciousSelfFit, "it misses its own patches, like the owner's first profile")
        XCTAssertTrue(check.identityCurves)
        XCTAssertTrue(check.isSuspicious)
    }

    func testAProfileWithoutItsOwnPatchesIsNotJudged() throws {
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData() as Data?)
        let check = ScannerProfileCheck.inspect(sRGB)
        XCTAssertNil(check.selfFit)
        XCTAssertFalse(check.identityCurves)
        XCTAssertFalse(check.isSuspicious)
        XCTAssertNil(ScannerProfileCheck.inspect(Data("not a profile".utf8)).selfFit)
    }

    func testOwnMeasurementsAcceptLabAndSkipBrokenTables() throws {
        let lab = """
        CTI3
        BEGIN_DATA_FORMAT
        SAMPLE_ID RGB_R RGB_G RGB_B LAB_L LAB_A LAB_B
        END_DATA_FORMAT
        BEGIN_DATA
        A1 100 50 0 50 10 -10
        END_DATA
        """
        let (rgb, reference) = try XCTUnwrap(ScannerProfileCheck.ownMeasurements(lab))
        XCTAssertEqual(rgb, [65535, 32768, 0])
        XCTAssertEqual(reference, [[50, 10, -10]])
        XCTAssertNil(ScannerProfileCheck.ownMeasurements(lab.replacingOccurrences(of: "RGB_B", with: "OTHER")))
    }

    // MARK: ColorChecker on measuring day

    func testTheColorCheckerOfMeasuringDayIsComparedWithTheFirst() throws {
        let measured = classic.patches.map(\.lab)
        let info = ScanFileInfo(bitsPerComponent: 16, dpi: 300, profileName: "ProPhoto RGB", embeddedICC: Data([1, 2]))
        let first = result(measured: measured, scanInfo: info)
        let same = try XCTUnwrap(RecheckComparison(first: first, again: result(measured: measured.map { [$0[0] + 0.3, $0[1], $0[2]] }, scanInfo: info)))
        XCTAssertTrue(same.isSame)
        XCTAssertLessThan(same.difference.mean, 0.5)

        let changed = try XCTUnwrap(RecheckComparison(first: first, again: result(measured: measured.map { [$0[0] - 4, $0[1], $0[2]] }, scanInfo: info)))
        XCTAssertFalse(changed.isSame, "the tone of the scan changed")

        var other = info
        other.bitsPerComponent = 8
        let otherFile = try XCTUnwrap(RecheckComparison(first: first, again: result(measured: measured, scanInfo: other)))
        XCTAssertFalse(otherFile.isSame, "saved as 8 bits")
        XCTAssertEqual(otherFile.fileDifferences.count, 1)

        XCTAssertFalse(try XCTUnwrap(RecheckComparison(first: first, again: result(measured: measured, scanInfo: info, profile: "embedded profile"))).isSame)
        XCTAssertNil(RecheckComparison(first: first, again: nil))
    }
}

/// The session of the assistant with the scanner first: steps, the second ColorChecker, files.
@MainActor
final class ScannerFirstSessionTests: XCTestCase {
    private func model() throws -> ValidationModel {
        let suite = "selphy-scanner-first-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return ValidationModel(settings: AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))), storeURL: nil)
    }

    private func check(info: ScanFileInfo? = nil) -> ScannerCheckResult {
        ScannerCheckResult(referenceID: "x", referenceTitle: "x", corners: [], measuredLab: [[50, 0, 0]], referenceLab: [[50, 0, 0]],
                           de00: [0], summary: DeltaStats([0]), profileUsed: "scanner profile", scanInfo: info)
    }

    func testTheStepsFollowTheThreeSessions() {
        XCTAssertEqual(ValidationStep.allCases, [.intro, .reference, .scannerCheck, .files, .printing, .scannerAgain, .scans, .visual, .report])
        XCTAssertEqual(ValidationStep.allCases.map(\.session), [.start, .scanner, .scanner, .printing, .printing, .measuring, .measuring, .measuring, .measuring])
        XCTAssertFalse(ValidationStep.scannerAgain.isVisible(in: .visual))
        XCTAssertTrue(ValidationStep.scannerAgain.isVisible(in: .scanner))
    }

    func testASavedSessionGoesOnAtTheFirstOpenStep() throws {
        let model = try model()
        XCTAssertEqual(model.resumeStep(profileChosen: false), .intro)
        XCTAssertEqual(model.resumeStep(profileChosen: true), .scannerCheck, "the scanner comes first")
        model.data.scannerCheck = check()
        XCTAssertEqual(model.resumeStep(profileChosen: true), .files)
        model.makePlan()
        model.data.exportedAt = Date()
        XCTAssertEqual(model.resumeStep(profileChosen: true), .printing, "every sheet is printed from the assistant first")
        for item in model.data.plan {
            model.data.printed[item.code] = PrintedSheet(date: Date(), printer: "Canon SELPHY CP1500", paper: PrinterSetup.borderlessPostcard)
        }
        XCTAssertEqual(model.resumeStep(profileChosen: true), .scannerAgain, "measuring day starts with the ColorChecker again")
        let rest = try XCTUnwrap(model.restUntil)
        XCTAssertEqual(rest.timeIntervalSince(try XCTUnwrap(model.lastPrinted)), 24 * 60 * 60, accuracy: 1, "scanned 24 hours after the last sheet")
        model.data.againCheck = check()
        XCTAssertEqual(model.resumeStep(profileChosen: true), .scans)
        model.data.mode = .visual
        XCTAssertEqual(model.resumeStep(profileChosen: true), .visual)
    }

    func testTheTwoColorCheckerScansAreKeptApart() throws {
        var data = ValidationSessionData()
        data.setCheckerScan(name: "first.tif", bookmark: Data([1]), .first)
        data.setCheckerScan(name: "again.png", bookmark: Data([2]), .again)
        data.setCorners([[1, 1], [2, 1], [1, 2], [2, 2]], .again)
        data.setCheck(check(), .again)
        XCTAssertEqual(data.checkerScanName(.first), "first.tif")
        XCTAssertEqual(data.checkerScanName(.again), "again.png")
        XCTAssertEqual(data.corners(.first), [])
        XCTAssertEqual(data.corners(.again).count, 4)
        XCTAssertNotNil(data.check(.again))
        XCTAssertNil(data.check(.first))
        data.setCorners([], .again)
        XCTAssertNil(data.againCheck, "new points invalidate the measurement")
        data.setCheck(check(), .first)
        data.setCheck(check(), .again)
        data.clearCheckerResults()
        XCTAssertNil(data.scannerCheck)
        XCTAssertNil(data.againCheck)
    }

    func testChartScansSavedDifferentlyFromTheColorCheckerAreFlagged() throws {
        var data = ValidationSessionData()
        let colorChecker = ScanFileInfo(bitsPerComponent: 16, dpi: 300, profileName: "ProPhoto RGB", embeddedICC: Data([1]))
        data.scannerCheck = check(info: colorChecker)
        data.scans["P01"] = ScanEntry(name: "P01.tif", bookmark: Data(), info: colorChecker)
        data.scans["P02"] = ScanEntry(name: "P02.png", bookmark: Data(), info: ScanFileInfo(bitsPerComponent: 8, dpi: 300, profileName: "ProPhoto RGB", embeddedICC: Data([1])))
        data.scans["P03"] = ScanEntry(name: "P03.tif", bookmark: Data())
        // The owner's case (2026-12-07): same settings, another "printed size" resolution in the file.
        data.scans["P04"] = ScanEntry(name: "P04.tif", bookmark: Data(),
                                      info: ScanFileInfo(bitsPerComponent: 16, dpi: 141, profileName: "ProPhoto RGB", embeddedICC: Data([1])))
        XCTAssertEqual(Set(data.scanDifferences.keys), ["P02"])
        // Measuring day's ColorChecker is the one the chart scans must match.
        data.againCheck = check(info: ScanFileInfo(bitsPerComponent: 8, dpi: 300, profileName: "ProPhoto RGB", embeddedICC: Data([1])))
        XCTAssertEqual(Set(data.scanDifferences.keys), ["P01", "P04"])
        XCTAssertTrue(ValidationModel.scanExtensions.contains("png"))
    }

    func testASessionOfVersion0010StillOpens() throws {
        let old = #"{"mode":"scanner","referenceID":"classic-before-2014","photos":[],"plan":[],"checklist":{},"record":"","corners":[],"scans":{"P01":{"name":"P01.tif","bookmark":""}},"visual":[],"scannerCheck":{"reference_id":"x","reference":"x","corners":[],"measured_lab":[[50,0,0]],"reference_lab":[[50,0,0]],"de00":[0],"summary":{"mean":0,"median":0,"p95":0,"max":0,"n":1},"profile_used":"scanner profile"}}"#
        let data = try JSONDecoder().decode(ValidationSessionData.self, from: Data(old.utf8))
        XCTAssertNotNil(data.scannerCheck)
        XCTAssertNil(data.scannerCheck?.scanInfo)
        XCTAssertNil(data.againCheck)
        XCTAssertEqual(data.againCorners, [])
        XCTAssertNil(data.scans["P01"]?.info)
        XCTAssertEqual(data.scanDifferences, [:], "nothing to compare without the file details")
    }

    func testTheReportTellsOfTheSecondColorCheckerAndOfDifferentScans() {
        let info = ScanFileInfo(bitsPerComponent: 16, dpi: 300, profileName: "ProPhoto RGB", embeddedICC: Data([1]))
        var first = check(info: info)
        first.measuredLab = [[50, 0, 0], [70, 10, 10]]
        first.referenceLab = [[50, 0, 0], [70, 10, 10]]
        var again = first
        again.measuredLab = [[46, 0, 0], [66, 10, 10]]
        let text = ValidationReport.markdown(results: [:], models: [:], scannerCheck: first, againCheck: again,
                                             scanDifferences: ["P04": ["8 bits per channel instead of 16"]], visual: [], record: "")
        XCTAssertTrue(text.contains("ColorChecker scanned again on measuring day"), text)
        XCTAssertTrue(text.contains("The scanning settings or the scanner changed"), text)
        XCTAssertTrue(text.contains("- P04: 8 bits per channel instead of 16"), text)
    }

    /// REPORT.md and the file for an AI are in English, whatever the language of the app.
    func testTheReportsAreInEnglishInEveryLanguage() throws {
        defer { Localizer.shared.language = .english }
        let sixteen = ScanFileInfo(bitsPerComponent: 16, dpi: 300, profileName: "ProPhoto RGB", embeddedICC: Data([1]))
        let eight = ScanFileInfo(bitsPerComponent: 8, dpi: 300, profileName: nil, embeddedICC: nil)
        func reports(_ language: AppLanguage) throws -> [String] {
            Localizer.shared.language = language
            var data = ValidationSessionData()
            data.importedReference = ReferenceSet(id: "imported-x", model: .classic24, edition: trf("imported from %@", "mine.csv"), note: "", source: "",
                                                  patches: ReferenceSet.default.patches)
            data.referenceID = "imported-x"
            var first = check(info: eight)
            first.referenceTitle = data.reference.title
            data.scannerCheck = first
            data.againCheck = check(info: sixteen)
            data.scans["P01"] = ScanEntry(name: "P01.tif", bookmark: Data(), info: eight)
            let findings = ValidationFindings.make(results: [:], models: [:], scannerCheck: data.scannerCheck, visual: [])
            return [ValidationReport.markdown(results: [:], models: [:], scannerCheck: data.scannerCheck, againCheck: data.againCheck,
                                              scanDifferences: data.scanDifferences(in: .report), visual: [], record: ""),
                    ValidationAIExport.markdown(session: data, models: [:], findings: findings,
                                                context: .init(appVersion: "1", date: Date(timeIntervalSince1970: 0), printerProfileName: "p", paper: nil))]
        }
        let english = try reports(.english)
        for text in english {
            XCTAssertTrue(text.contains("ColorChecker Classic (24 patches), imported from mine.csv"), text)
            XCTAssertTrue(text.contains("The scan has 8 bits per channel"), text)
            XCTAssertTrue(text.contains("- P01: 8 bits per channel instead of 16; embedded profile “none” instead of “ProPhoto RGB”"), text)
        }
        for language in AppLanguage.allCases { XCTAssertEqual(try reports(language), english, language.rawValue) }
    }

    func testTheTitleOfAReferenceIsPutBackInEnglish() {
        for language in AppLanguage.allCases {
            let model = language.table?["ColorChecker SG (140 patches)"] ?? "ColorChecker SG (140 patches)"
            let imported = (language.table?["imported from %@"] ?? "imported from %@").replacingOccurrences(of: "%@", with: "a, b.txt")
            XCTAssertEqual(ReferenceSet.inEnglish(model + ", " + imported), "ColorChecker SG (140 patches), imported from a, b.txt", language.rawValue)
            XCTAssertEqual(ReferenceSet.inEnglish(model + ", from November 2014"), "ColorChecker SG (140 patches), from November 2014", language.rawValue)
        }
        XCTAssertEqual(ReferenceSet.inEnglish("x"), "x")
    }

    func testTheScannerProfileIsRememberedBetweenSessions() throws {
        let suite = "selphy-scanner-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let profile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/scanner-shaper.icc")
        let model = ValidationModel(settings: settings, storeURL: nil)
        XCTAssertNil(model.data.scannerProfileName, "nothing remembered yet")
        model.setScannerProfile(profile)
        XCTAssertEqual(settings.scannerProfileName, "scanner-shaper.icc", "a profile chosen in a session is remembered")
        XCTAssertEqual(model.data.scannerProfileDigest, ContentDigest.of(try Data(contentsOf: profile)), "its SHA-256 is kept")
        model.reset()
        XCTAssertEqual(model.data.scannerProfileName, "scanner-shaper.icc", "a new session starts with it")
        model.setScannerProfile(nil)
        XCTAssertNil(model.data.scannerProfileName)
        XCTAssertEqual(settings.scannerProfileName, "scanner-shaper.icc", "removing it from a session keeps the remembered one")
        XCTAssertEqual(ValidationModel(settings: settings, storeURL: nil).data.scannerProfileName, "scanner-shaper.icc")
        settings.clearScannerProfile()
        XCTAssertNil(ValidationModel(settings: settings, storeURL: nil).data.scannerProfileName)

        let text = ValidationReport.markdown(results: [:], models: [:], scannerCheck: nil, visual: [], record: "",
                                             scannerProfile: ("scan.icc", Data([0xab, 0x01])))
        XCTAssertTrue(text.contains("Scanner profile: scan.icc (SHA-256 ab01)."), text)
    }
}
