import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import SELPHYCP1500Print

/// The validation session survives what can happen to its file between the two sessions of the
/// physical test (an unreadable file, a file from an older version, a failed save), and the
/// files it refers to stay reachable when they are moved.
@MainActor
final class SessionStorageTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-session-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func settings() throws -> AppSettings {
        let suite = "selphy-session-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    private func files(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// *Stop* while a sheet prints: the sheet is still followed; pressed again, it is not waited for.
    func testStoppingTheAssistantWaitsForTheSheetBeingPrinted() async throws {
        let model = ValidationModel(settings: try settings(), storeURL: nil)
        let following = Task { () -> PrintMonitor.Progress in
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
            return .unknown
        }
        model.followTask = following
        model.stopPrintingSheets()
        XCTAssertTrue(model.stopsAfterSheet)
        XCTAssertFalse(following.isCancelled)
        model.stopPrintingSheets()
        XCTAssertTrue(following.isCancelled)
        let result = await following.value
        XCTAssertEqual(result, .unknown)
    }

    func testAnUnreadableSessionIsKeptAsideAndReported() throws {
        let folder = try folder()
        let store = folder.appendingPathComponent("validation-session.json")
        let garbage = Data("{ not a session".utf8)
        try garbage.write(to: store)

        let model = ValidationModel(settings: try settings(), storeURL: store)
        XCTAssertEqual(model.data.mode, ValidationSessionData().mode, "a new session")
        let warning = try XCTUnwrap(model.storageWarning)
        let kept = try XCTUnwrap(try files(in: folder).first { $0.hasPrefix("validation-session-unreadable-") })
        XCTAssertTrue(warning.contains(kept), warning)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(kept)), garbage, "kept untouched")

        // Working on the new session saves it without touching the copy.
        model.data.mode = .visual
        XCTAssertEqual(ValidationModel(settings: try settings(), storeURL: store).data.mode, .visual)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(kept)), garbage)
        XCTAssertNotNil(model.storageWarning, "the warning stays until a new session is started")
        model.reset()
        XCTAssertNil(model.storageWarning)
    }

    func testASessionFromAFutureVersionIsNotOverwritten() throws {
        let folder = try folder()
        let store = folder.appendingPathComponent("validation-session.json")
        // A mode this version does not know: unreadable here, but it must survive.
        let future = Data(#"{"mode":"spectrophotometer","record":"keep me"}"#.utf8)
        try future.write(to: store)
        let model = ValidationModel(settings: try settings(), storeURL: store)
        XCTAssertNotNil(model.storageWarning)
        model.data.record = "new"
        let kept = try XCTUnwrap(try files(in: folder).first { $0.contains("unreadable") })
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(kept)), future)
    }

    func testASessionWrittenByAnOlderVersionLoadsWithItsValues() throws {
        var data = ValidationSessionData()
        data.mode = .visual
        data.record = "printed on Tuesday"
        data.checklist = ["fresh cartridge": true]
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
        // An older version did not have these fields.
        for key in ["visual", "corners", "printerProfileDigest", "scans", "importedReference"] { object.removeValue(forKey: key) }
        let older = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(ValidationSessionData.self, from: older)
        XCTAssertEqual(decoded.mode, .visual)
        XCTAssertEqual(decoded.record, "printed on Tuesday")
        XCTAssertEqual(decoded.checklist, ["fresh cartridge": true])
        XCTAssertEqual(decoded.scans, [:])
        XCTAssertEqual(decoded.visual, [])

        let folder = try folder()
        let store = folder.appendingPathComponent("validation-session.json")
        try older.write(to: store)
        let model = ValidationModel(settings: try settings(), storeURL: store)
        XCTAssertNil(model.storageWarning)
        XCTAssertEqual(model.data.record, "printed on Tuesday")
        XCTAssertEqual(model.data.visual.count, PhotoRole.allCases.count, "missing parts get their defaults")
        // Every field still round-trips.
        XCTAssertEqual(try JSONDecoder().decode(ValidationSessionData.self, from: JSONEncoder().encode(model.data)), model.data)
    }

    func testAFailedSaveIsReportedAndClearedOnceSavingWorksAgain() throws {
        let folder = try folder()
        let missing = folder.appendingPathComponent("not-yet", isDirectory: true)
        let store = missing.appendingPathComponent("validation-session.json")
        let model = ValidationModel(settings: try settings(), storeURL: store)
        model.data.record = "first"
        XCTAssertNotNil(model.storageWarning, "the folder does not exist: the save fails")

        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: true)
        model.data.record = "second"
        XCTAssertNil(model.storageWarning)
        XCTAssertEqual(ValidationModel(settings: try settings(), storeURL: store).data.record, "second")
    }

    /// Issue #2 (the Dock icon kept bouncing, no window): the bookmarks read at launch must never
    /// show a dialog or try to mount a disconnected disk or share, and still open local folders.
    func testLaunchBookmarksNeverMountOrAsk() throws {
        let options = Bookmarks.launchResolution
        XCTAssertTrue(options.contains(.withSecurityScope))
        XCTAssertTrue(options.contains(.withoutUI))
        XCTAssertTrue(options.contains(.withoutMounting))

        let folder = try folder()
        let settings = try settings()
        try settings.chooseAirDropFolder(at: folder)
        XCTAssertEqual(try settings.airDropFolder()?.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
        try settings.choosePrintRecordsFolder(at: folder)
        XCTAssertEqual(try settings.printRecordsFolder()?.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
    }

    func testBookmarksOfMovedFilesAreRenewed() throws {
        let folder = try folder()
        let original = folder.appendingPathComponent("scan.tif")
        try Data("scan".utf8).write(to: original)
        let bookmark = try Bookmarks.make(original)
        XCTAssertNil(Bookmarks.renewed(bookmark), "a current bookmark is left alone")

        let moved = folder.appendingPathComponent("scan renamed.tif")
        try FileManager.default.moveItem(at: original, to: moved)
        var stale = false
        let resolved = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        XCTAssertEqual(resolved.standardizedFileURL.path, moved.standardizedFileURL.path, "the system finds the moved file")
        guard stale else { return }   // the system decides when a bookmark is stale

        let renewed = try XCTUnwrap(Bookmarks.renewed(bookmark))
        var stillStale = true
        let again = try URL(resolvingBookmarkData: renewed, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stillStale)
        XCTAssertFalse(stillStale)
        XCTAssertEqual(again.standardizedFileURL.path, moved.standardizedFileURL.path)

        var session = ValidationSessionData()
        session.scans["A1"] = ScanEntry(name: "scan.tif", bookmark: bookmark)
        session.colorCheckerScanBookmark = bookmark
        XCTAssertTrue(session.renewStaleBookmarks())
        XCTAssertNotEqual(session.scans["A1"]?.bookmark, bookmark)
        XCTAssertNotEqual(session.colorCheckerScanBookmark, bookmark)
        XCTAssertFalse(session.renewStaleBookmarks(), "nothing left to renew")
    }

    func testScopedAccessReturnsAndRethrows() throws {
        let url = FileManager.default.temporaryDirectory
        XCTAssertEqual(url.withSecurityScope { $0 }, url)
        struct Failure: Error {}
        XCTAssertThrowsError(try url.withSecurityScope { _ in throw Failure() })
    }
}

/// The sRGB copy of a photo with its own profile (the "uncorrected" layers) is made from the
/// pixels already decoded, in parallel strips, and matches decoding the file again into sRGB.
final class SRGBConversionTests: XCTestCase {
    private func writeP3Photo(width: Int, height: Int) throws -> URL {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        // Saturated ramps (outside sRGB too), neutrals and a hard edge across strip boundaries.
        for x in 0..<width {
            let t = CGFloat(x) / CGFloat(width - 1)
            context.setFillColor(CGColor(colorSpace: space, components: [t, 1 - t, 0.3 + 0.7 * t * t, 1])!)
            context.fill(CGRect(x: x, y: 0, width: 1, height: height / 2))
            context.setFillColor(CGColor(colorSpace: space, components: [t, t, t, 1])!)
            context.fill(CGRect(x: x, y: height / 2, width: 1, height: height - height / 2))
        }
        context.setFillColor(CGColor(colorSpace: space, components: [0, 0.9, 0.1, 1])!)
        context.fill(CGRect(x: width / 3, y: height / 4, width: width / 3, height: height / 2))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-p3-\(UUID().uuidString).png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func eightBit(_ loaded: ColorCorrectionService.LoadedSource) throws -> [UInt8] {
        [UInt8](try ColorCorrectionService.convertRGBX16Pixels(
            loaded.pixels, width: loaded.width, height: loaded.height, transform: nil, orientation: loaded.orientation))
    }

    func testTheInMemoryConversionMatchesDecodingAgainIntoSRGB() throws {
        let url = try writeP3Photo(width: 997, height: 613)
        let loaded = try ColorCorrectionService.loadSource(from: url)
        XCTAssertNotNil(loaded.embeddedICC, "the test photo carries Display P3")
        let converted = try ColorCorrectionService.convertedToSRGB(loaded)
        XCTAssertNil(converted.embeddedICC)
        XCTAssertEqual(converted.interpretation, .convertedToSRGB)
        let reference = try eightBit(ColorCorrectionService.loadSource(from: url, forceSRGB: true))
        let fast = try eightBit(converted)
        XCTAssertEqual(reference.count, fast.count)
        var maximum = 0, differing = 0
        for index in reference.indices where index % 4 != 3 {
            let delta = abs(Int(reference[index]) - Int(fast[index]))
            maximum = max(maximum, delta)
            if delta > 0 { differing += 1 }
        }
        XCTAssertLessThanOrEqual(maximum, 1, "same ColorSync conversion, at most a rounding step apart")
        // ColorSync gets 16-bit input here instead of the file's 8 bits: a few values round the
        // other way (one step in 255, invisible, and only in the uncorrected comparison layer).
        XCTAssertLessThan(Double(differing) / Double(reference.count * 3 / 4), 0.03, "a few per cent of channels, measured at about 1.2%")
        diagnostic("Preview check sRGB copy: max difference \(maximum), \(differing) of \(reference.count * 3 / 4) channels differ")
    }

    func testTheStripsDoNotChangeTheResult() throws {
        let url = try writeP3Photo(width: 640, height: 481)
        let loaded = try ColorCorrectionService.loadSource(from: url)
        let whole = try ColorCorrectionService.convertedToSRGB(loaded, strips: 1).pixels
        for strips in [2, 7, 481, 2000] {
            XCTAssertEqual(try ColorCorrectionService.convertedToSRGB(loaded, strips: strips).pixels, whole, "\(strips) strips")
        }
    }

    func testAPhotoWithoutProfileIsLeftAsItIs() throws {
        let loaded = ColorCorrectionService.LoadedSource(
            pixels: Data(repeating: 7, count: 8 * 8 * 8), width: 8, height: 8, orientation: 1, embeddedICC: nil,
            interpretation: .assumedSRGB, dpi: nil, profileName: nil, colorModel: nil)
        XCTAssertEqual(try ColorCorrectionService.convertedToSRGB(loaded).pixels, loaded.pixels)
    }
}

/// The five test pictures that come with the app, and their use in the validation assistant.
@MainActor
final class BuiltInTestPhotoTests: XCTestCase {
    func testThePhotographsAreThereAsPrintReadySRGB() throws {
        XCTAssertTrue(BuiltInTestPhotos.available)
        for role in [PhotoRole.portraitFlowers, .landscape, .market] {
            let url = try XCTUnwrap(BuiltInTestPhotos.url(for: role))
            let loaded = try ColorCorrectionService.loadSource(from: url)
            XCTAssertEqual(loaded.width, 1800, role.rawValue)
            XCTAssertEqual(loaded.height, 1200, role.rawValue)
            XCTAssertEqual(loaded.dpi?.width ?? 0, 300, accuracy: 1, "6 x 4 in at 300 ppi")
            XCTAssertEqual(loaded.interpretation, .embeddedProfile, "\(role.rawValue) carries its sRGB profile")
        }
    }

    func testThePatternIsASixteenBitLinearProPhotoPicture() throws {
        let url = try XCTUnwrap(BuiltInTestPhotos.url(for: .pattern))
        let loaded = try ColorCorrectionService.loadSource(from: url)
        XCTAssertEqual(loaded.width, 1800)
        XCTAssertEqual(loaded.height, 1200)
        let icc = try XCTUnwrap(loaded.embeddedICC, "the pattern carries its own profile")
        XCTAssertTrue(String(decoding: icc, as: UTF8.self).contains("Linear ProPhoto RGB"), "wider than any printer, on purpose")
        // The neutral ramp, where scripts/make-pattern-chart.py says it drew it, is neutral and
        // rises steadily from black to white once converted to sRGB.
        struct Layout: Decodable { var width: Int; var height: Int; var regions: [String: [Int]] }
        let layoutURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Packaging/TestPhotos/pattern-layout.json")
        let layout = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: layoutURL))
        XCTAssertEqual([layout.width, layout.height], [loaded.width, loaded.height], "the layout belongs to this picture")
        let ramp = try XCTUnwrap(layout.regions["neutral ramp"])   // x0, y0, x1, y1
        let srgb = try ColorCorrectionService.loadSource(from: url, forceSRGB: true)
        let pixels = [UInt8](try ColorCorrectionService.convertRGBX16Pixels(srgb.pixels, width: srgb.width, height: srgb.height, transform: nil, orientation: 1))
        let row = (ramp[1] + ramp[3]) / 2 * srgb.width * 4
        var previous = -1, cast = 0, steps = 0
        for x in stride(from: ramp[0] + 2, to: ramp[2] - 2, by: 3) {
            let i = row + x * 4
            cast = max(cast, abs(Int(pixels[i]) - Int(pixels[i + 1])), abs(Int(pixels[i + 1]) - Int(pixels[i + 2])))
            // Rising; the colour conversion may round one level back now and then.
            XCTAssertGreaterThanOrEqual(Int(pixels[i + 1]), previous - 1, "x \(x)")
            if Int(pixels[i + 1]) > previous { steps += 1 }
            previous = Int(pixels[i + 1])
        }
        XCTAssertLessThanOrEqual(cast, 2, "no cast on the neutral ramp")
        XCTAssertGreaterThan(steps, 150, "a smooth ramp, not a few bands")
        XCTAssertLessThan(Int(pixels[row + (ramp[0] + 2) * 4 + 1]), 10, "starts at black")
        XCTAssertGreaterThan(previous, 245, "ends at white")
    }

    func testThePortraitAmongLeavesIsAnAdobeRGBPhotograph() throws {
        let url = try XCTUnwrap(BuiltInTestPhotos.url(for: .portraitLeaves))
        let loaded = try ColorCorrectionService.loadSource(from: url)
        XCTAssertEqual(loaded.width, 667)
        XCTAssertEqual(loaded.height, 1000, "portrait-oriented")
        let icc = try XCTUnwrap(loaded.embeddedICC, "the photograph carries its profile")
        XCTAssertTrue(String(decoding: icc, as: UTF8.self).contains("Adobe RGB"), "a source wider than sRGB, part of the test")
    }

    /// A session of 0.0.11 (synthetic pictures) saved before its files were exported.
    private func oldSession(exported: Bool) -> ValidationSessionData {
        var data = ValidationSessionData()
        let old: [PhotoRole] = [.portrait, .foliageSky, .lowKey, .blackAndWhite, .portraitLeaves]
        data.photos = old.map { PhotoSlot(role: $0, name: BuiltInTestPhotos.fileName(for: $0), bookmark: Data(), builtIn: true) }
        // 0.0.11 printed each version of a photograph on a sheet of its own.
        let contents: [PlanItem.Content] = ChartVariant.allCases.map { .chart($0) }
            + old.flatMap { [.photo($0, corrected: false), .photo($0, corrected: true)] }
        data.plan = contents.enumerated().map { PlanItem(code: String(format: "P%02d", $0.offset + 1), content: $0.element) }
        data.visual = old.map { VisualVerdict(photoRole: $0.rawValue) }
        data.visual[4].choice = .corrected
        if exported { data.exportedAt = Date(timeIntervalSince1970: 1_800_000_000) }
        return data
    }

    private func load(_ data: ValidationSessionData) throws -> ValidationModel {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-roles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appendingPathComponent("validation-session.json")
        try JSONEncoder().encode(data).write(to: store)
        let suite = "selphy-roles-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return ValidationModel(settings: AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))), storeURL: store)
    }

    func testASessionWithTheRetiredPicturesMovesToTheNewSetBeforePrinting() throws {
        let model = try load(oldSession(exported: false))
        XCTAssertNil(model.storageWarning, "the old session reads")
        XCTAssertEqual(model.data.photos.map(\.role), PhotoRole.allCases, "the built-in pictures are the new ones")
        XCTAssertTrue(model.data.photos.allSatisfy { $0.builtIn == true && $0.url != nil })
        XCTAssertTrue(model.data.plan.isEmpty, "the plan is made again with the new pictures")
        XCTAssertEqual(model.data.visual.map(\.photoRole), PhotoRole.allCases.map(\.rawValue))
        XCTAssertEqual(model.data.visual[0].choice, .corrected, "the verdict on the portrait among leaves is kept")
    }

    func testAPlanWithSeparatePhotoSheetsIsMadeAgainBeforePrinting() throws {
        var data = ValidationSessionData()
        data.photos = PhotoRole.allCases.map { PhotoSlot(role: $0, name: BuiltInTestPhotos.fileName(for: $0), bookmark: Data(), builtIn: true) }
        data.plan = [PlanItem(code: "P01", content: .chart(.v0)), PlanItem(code: "P02", content: .photo(.market, corrected: false)),
                     PlanItem(code: "P03", content: .photo(.market, corrected: true))]
        let model = try load(data)
        XCTAssertTrue(model.data.plan.isEmpty, "made again with one sheet per photograph")
        XCTAssertEqual(model.data.photos, data.photos, "the pictures stay")
        var exported = data
        exported.exportedAt = Date()
        XCTAssertEqual(try load(exported).data.plan, data.plan, "a printed plan stays")
        XCTAssertEqual(try load(ValidationSessionData()).data.photos, [], "a saved session without photographs keeps none")
    }

    func testAnExportedSessionWithTheRetiredPicturesIsFinishedAsPrinted() throws {
        let saved = oldSession(exported: true)
        let model = try load(saved)
        XCTAssertEqual(model.data.plan, saved.plan, "the sheets already printed keep their codes")
        XCTAssertEqual(model.data.photos, saved.photos)
        let shown = PhotoRole.known.filter { role in model.data.plan.contains { $0.content.photoRole == role } }
        XCTAssertEqual(shown, [.portraitLeaves, .portrait, .foliageSky, .lowKey, .blackAndWhite], "the visual step lists what was printed")
        XCTAssertFalse(PhotoRole.allCases.contains(.portrait), "a new session never offers them")
    }

    func testTheAssistantCanUseThemAndPrintThem() throws {
        let suite = "selphy-builtin-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let model = ValidationModel(settings: settings, storeURL: nil)
        XCTAssertEqual(model.data.photos.map(\.role), PhotoRole.allCases, "a new session starts with them")
        model.setPhoto(nil, for: .market)
        XCTAssertEqual(model.data.photos.count, 4)
        model.reset()
        XCTAssertEqual(model.data.photos.count, 5, "and so does the next one")
        model.setPhoto(nil, for: .market)
        model.useBuiltInPhotos()
        XCTAssertEqual(model.data.photos.map(\.role), PhotoRole.allCases)
        XCTAssertTrue(model.data.photos.allSatisfy { $0.builtIn == true && $0.url != nil })
        // A session saved with built-in pictures reads back (and has no bookmark to renew).
        let encoded = try JSONEncoder().encode(model.data)
        var decoded = try JSONDecoder().decode(ValidationSessionData.self, from: encoded)
        XCTAssertEqual(decoded.photos, model.data.photos)
        XCTAssertFalse(decoded.renewStaleBookmarks())

        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"] else {
            throw XCTSkip("Set SELPHY_TEST_PRINTER_PROFILE to write the print set.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-builtin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = ValidationPlan.make(mode: .scanner, photos: PhotoRole.allCases, seed: 9)
        let target = try ValidationModel.writePrintSet(plan: plan, photos: model.data.photos, folder: folder,
                                                       profileURL: URL(fileURLWithPath: path))
        let printed = try FileManager.default.contentsOfDirectory(atPath: target.path).filter { $0.hasSuffix(".png") }
        XCTAssertEqual(printed.count, plan.count, "chart variants plus one sheet per picture")
        XCTAssertEqual(printed.count, 10)
        for item in plan {
            guard case .photoPair(let role, let correctedFirst) = item.content else { continue }
            let sheet = try PairSheet.image(at: target.appendingPathComponent("\(item.code).png"))
            let original = try PairSheet.originalAsSRGB(try XCTUnwrap(BuiltInTestPhotos.url(for: role)))
            let layout = PairSheet.layout(width: original.width, height: original.height)
            XCTAssertEqual([sheet.width, sheet.height], [layout.width, layout.height], role.rawValue)
            XCTAssertEqual(layout.sideBySide, role == .portraitLeaves, "only the upright portrait goes side by side")
            // The original half is the original converted to sRGB, the other one is not.
            let originalRect = correctedFirst ? layout.second : layout.first
            let correctedRect = correctedFirst ? layout.first : layout.second
            let reference = try mean(of: original, in: CGRect(x: 0, y: 0, width: original.width, height: original.height))
            let originalHalf = try mean(of: sheet, in: originalRect)
            let correctedHalf = try mean(of: sheet, in: correctedRect)
            // Scaling moves the mean a little where the picture has sharp, clipped detail (the
            // pattern's labels, frames and saturated ramps); a wrong colour conversion would move
            // it by tens of levels.
            for c in 0..<3 {
                XCTAssertEqual(originalHalf[c], reference[c], accuracy: 3, "\(role.rawValue): the original half keeps the original's colours")
            }
            XCTAssertGreaterThan(zip(originalHalf, correctedHalf).map { abs($0 - $1) }.max() ?? 0, 1, "\(role.rawValue): the correction shows")
        }
    }

    /// Mean 8-bit RGB of a rectangle (pixel coordinates from the top-left corner).
    private func mean(of image: CGImage, in rect: CGRect, step sampling: Int = 1) throws -> [Double] {
        let bytes = try XCTUnwrap(image.dataProvider?.data as Data?)
        let step = image.bitsPerPixel / 8
        var sum = [0.0, 0.0, 0.0], count = 0.0
        for y in stride(from: Int(rect.minY), to: Int(rect.maxY), by: sampling) {
            for x in stride(from: Int(rect.minX), to: Int(rect.maxX), by: sampling) {
                let i = y * image.bytesPerRow + x * step
                for c in 0..<3 { sum[c] += Double(bytes[i + c]) }
                count += 1
            }
        }
        return sum.map { $0 / count }
    }

    func testAPairSheetPutsBothVersionsUnchangedInTheirHalves() throws {
        func solid(_ rgb: [UInt8], width: Int, height: Int) throws -> CGImage {
            var pixels = Data(count: width * height * 4)
            for i in 0..<(width * height) { pixels[i * 4] = rgb[0]; pixels[i * 4 + 1] = rgb[1]; pixels[i * 4 + 2] = rgb[2]; pixels[i * 4 + 3] = 255 }
            return try ColorCorrectionService.makeImage(rgbx: pixels, width: width, height: height, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
        for (width, height) in [(300, 200), (200, 300)] {
            let original = try solid([40, 120, 200], width: width, height: height)
            let corrected = try solid([200, 90, 30], width: width, height: height)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-pair-\(UUID().uuidString).png")
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            try PairSheet.write(original: original, corrected: corrected, correctedFirst: true, to: url)
            let sheet = try PairSheet.image(at: url)
            let layout = PairSheet.layout(width: width, height: height)
            XCTAssertEqual([sheet.width, sheet.height], height > width ? [1748, 1181] : [1181, 1748],
                           "the borderless Postcard in printer dots, turned to fit two copies")
            XCTAssertEqual(layout.sideBySide, height > width)
            XCTAssertFalse(layout.first.intersects(layout.second))
            for rect in [layout.first, layout.second] {
                XCTAssertGreaterThanOrEqual(rect.minX, CGFloat(PairSheet.margin))
                XCTAssertGreaterThanOrEqual(rect.minY, CGFloat(PairSheet.margin))
                XCTAssertLessThanOrEqual(rect.maxX, CGFloat(layout.width - PairSheet.margin))
                XCTAssertLessThanOrEqual(rect.maxY, CGFloat(layout.height - PairSheet.margin))
            }
            // Inside the halves, the values are exactly the ones given: no colour conversion.
            XCTAssertEqual(try mean(of: sheet, in: layout.first.insetBy(dx: 8, dy: 8)), [200, 90, 30], "corrected first")
            XCTAssertEqual(try mean(of: sheet, in: layout.second.insetBy(dx: 8, dy: 8)), [40, 120, 200], "then the original")
            XCTAssertEqual(try mean(of: sheet, in: CGRect(x: 0, y: 0, width: 40, height: 40)), [255, 255, 255], "white border")
        }
    }

    /// Many copies with the same names, saved twice in one folder: each has a name and its own content; if one fails, none stays.
    func testManyCopiesAreAllSavedOrNone() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-many-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("saved", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var copies: [URL] = []
        for index in 0..<150 {
            let folder = root.appendingPathComponent("\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            copies.append(folder.appendingPathComponent("photo \(index % 10).png"))
            try Data("copy \(index)".utf8).write(to: copies[index])
        }
        let saved = try ExportService.save(copies: copies, to: target) + ExportService.save(copies: copies, to: target)
        XCTAssertEqual(Set(saved.map(\.path)).count, 300)
        XCTAssertEqual(try saved.map { try Data(contentsOf: $0) }, try (copies + copies).map { try Data(contentsOf: $0) })
        try FileManager.default.removeItem(at: copies[149])
        XCTAssertThrowsError(try ExportService.save(copies: copies, to: target))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path).count, 300)
    }
}
