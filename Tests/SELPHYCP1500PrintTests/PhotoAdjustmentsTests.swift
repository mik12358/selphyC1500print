import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import SELPHYCP1500Print

/// The adjustments of a photo (2.3): what is kept, and that the preview, the copies and the statistics all use them. The
/// colours themselves are tested in the core (Tests/CoreTests) and against the Python reference (validation).
@MainActor
final class PhotoAdjustmentsTests: XCTestCase {
    private typealias Control = PhotoAdjustments.Control
    private let some = PhotoAdjustments([.exposure: 5, .contrast: 20, .shadows: 30, .temperature: 40, .vibrance: 25])

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-adjust-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func profile() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"] else {
            throw XCTSkip("Set SELPHY_TEST_PRINTER_PROFILE to run real-profile integration tests.")
        }
        return URL(fileURLWithPath: path)
    }

    /// Many colours, light and dark, in the colour space given.
    private func photo(_ name: String, in folder: URL, space: CFString = CGColorSpace.sRGB, width: Int = 240, height: Int = 160) throws -> URL {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                bytes[i] = UInt8(x * 255 / (width - 1))
                bytes[i + 1] = UInt8(y * 255 / (height - 1))
                bytes[i + 2] = UInt8((x + y) * 255 / (width + height - 2))
            }
        }
        let image = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: try XCTUnwrap(CGColorSpace(name: space)), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData)), decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        return try write(image, to: folder.appendingPathComponent(name))
    }

    private func write(_ image: CGImage, to url: URL) throws -> URL {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { raw in
            let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                                  bytesPerRow: image.width * 4, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        // The fourth byte is no colour, and not every image has the same in it.
        for index in stride(from: 3, to: bytes.count, by: 4) { bytes[index] = 255 }
        return bytes
    }

    private func pixels(of url: URL) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try pixels(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
    }

    private func copies(_ photos: [URL], _ adjustments: [URL: PhotoAdjustments] = [:], reusing ready: [URL: URL] = [:],
                        in parent: URL) throws -> ColorCorrectionService.Result {
        try ColorCorrectionService.prepareCopies(from: photos, printerProfileURL: try profile(), intent: .perceptual, blackPointCompensation: true,
                                                 adjustments: adjustments, reusing: ready, temporaryParent: parent)
    }

    private func options(_ adjustments: PhotoAdjustments = .none) -> PreviewService.Options {
        var options = PreviewService.Options(intent: .perceptual, blackPointCompensation: true)
        options.adjustments = adjustments
        return options
    }

    private func meanDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(max(1, a.count))
    }

    // MARK: What is kept

    func testValuesStayWholeAndWithinTheirLimits() {
        var adjustments = PhotoAdjustments([.exposure: 40, .tint: -300, .contrast: 0])
        XCTAssertEqual(adjustments[.exposure], 15)
        XCTAssertEqual(adjustments[.tint], -100)
        XCTAssertFalse(adjustments.isNone)
        adjustments[.exposure] = 0
        adjustments[.tint] = 0
        XCTAssertEqual(adjustments, .none, "back to 0 is the same as never touched")
    }

    func testTextOfAValueAndBack() {
        XCTAssertEqual(Control.exposure.text(3, decimalSeparator: ","), "+0,3")
        XCTAssertEqual(Control.exposure.text(-15, decimalSeparator: "."), "\u{2212}1.5")
        XCTAssertEqual(Control.contrast.text(0, decimalSeparator: "."), "0")
        for control in Control.allCases {
            for value in -control.limit...control.limit {
                XCTAssertEqual(control.value(from: control.text(value, decimalSeparator: ",")), value)
            }
        }
        XCTAssertEqual(Control.exposure.value(from: " +0.25 ev"), 3)
        XCTAssertEqual(Control.exposure.value(from: "9"), 15)
        for wrong in ["", "abc", "nan", "1e999", "1,2,3"] { XCTAssertNil(Control.contrast.value(from: wrong), wrong) }
    }

    func testAdjustmentsThatCannotBeReadAreLeftOutAlone() throws {
        let data = try JSONEncoder().encode(some)
        XCTAssertEqual(try JSONDecoder().decode(PhotoAdjustments.self, from: data), some)
        let odd = Data(#"{"photos":[{"caption":"a","adjustments":{"contrast":"x","shadows":900,"later":1}},{"caption":"b","adjustments":7,"testSheet":{"kind":"later"}}],"places":[],"perSheet":1,"version":1}"#.utf8)
        let work = try JSONDecoder().decode(SavedWork.self, from: odd)
        XCTAssertEqual(work.photos.map(\.caption), ["a", "b"], "the list is never lost")
        XCTAssertNil(work.photos[1].testSheet?.value)
        XCTAssertEqual(work.photos.map(\.adjustments), [PhotoAdjustments([.shadows: 100]), PhotoAdjustments.none])
    }

    func testCopyPasteAndApplyToAll() {
        let edits = PhotoEdits()
        let a = URL(fileURLWithPath: "/p/a.jpg"), b = URL(fileURLWithPath: "/p/b.jpg"), c = URL(fileURLWithPath: "/p/c.jpg")
        edits.set(some, for: a)
        edits.set(-10, of: .tint, for: b)
        XCTAssertEqual(edits.adjusted, [a, b])
        edits.copy(from: a)
        XCTAssertEqual(edits.copied, some)
        XCTAssertEqual(edits.replaced(applying: a, to: [a, b, c]), 1, "only b has its own")
        edits.apply(from: a, to: [a, b, c])
        XCTAssertEqual(edits.replaced(applying: a, to: [a, b, c]), 0)
        XCTAssertEqual(edits.all(of: [a, b, c]), [a: some, b: some, c: some])
        edits.clear(a)
        XCTAssertEqual(edits.adjusted, [b, c])
        XCTAssertTrue(edits.adjustments(of: a).isNone, "removed and added again, it starts untouched")
        edits.clearAll()
        XCTAssertTrue(edits.adjusted.isEmpty)
    }

    // MARK: The copies

    func testWithoutAdjustmentsNotABitChanges() throws {
        let folder = try folder()
        let file = try photo("a.png", in: folder, space: CGColorSpace.displayP3)
        let plain = try copies([file], in: folder), zero = try copies([file], [file: .none], in: folder)
        XCTAssertEqual(try pixels(of: plain.files[0]), try pixels(of: zero.files[0]))
        // The assistant and everyone who does not say so gets them unadjusted, also for a photo adjusted in the list.
        PhotoEdits.shared.set(some, for: file)
        defer { PhotoEdits.shared.clear(file) }
        XCTAssertEqual(try pixels(of: plain.files[0]), try pixels(of: copies([file], in: folder).files[0]))
    }

    /// What prints is what the preview showed.
    func testTheCopyIsThePreview() throws {
        let folder = try folder(), icc = try Data(contentsOf: try profile())
        for space in [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.adobeRGB1998] {
            let file = try photo("photo.png", in: folder, space: space)
            let copy = try pixels(of: try copies([file], [file: some], in: folder).files[0])
            let preview = try PreviewSession().makePreview(sourceURL: file, printerICC: icc, display: nil, options: options(some))
            let transform = try PreviewService.PreviewTransform(printerICC: icc, displayICC: nil, simulatePaperWhite: false, blackPointCompensation: false)
            let shown = transform.render(rgbx: Data(copy), width: 240, height: 160, countOutOfGamut: false).pixels
            XCTAssertEqual(meanDifference(try pixels(preview.corrected), try pixels(ColorCorrectionService.makeImage(
                rgbx: shown, width: 240, height: 160, colorSpace: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))))), 0, "\(space)")
            let untouched = try PreviewSession().makePreview(sourceURL: file, printerICC: icc, display: nil, options: options())
            XCTAssertGreaterThan(meanDifference(try pixels(preview.corrected), try pixels(untouched.corrected)), 3)
            XCTAssertEqual(try pixels(preview.original), try pixels(untouched.original), "the original is the file, always")
            XCTAssertEqual(meanDifference(try pixels(untouched.adjusted), try pixels(untouched.original)), 0)
            XCTAssertGreaterThan(meanDifference(try pixels(preview.adjusted), try pixels(preview.original)), 3)
        }
    }

    /// The first step of a control goes through the working space, 0 does not: no visible jump between them.
    func testTheFirstStepOfAControlDoesNotJump() throws {
        let folder = try folder()
        for space in [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.adobeRGB1998] {
            let file = try photo("photo.png", in: folder, space: space)
            let zero = try pixels(of: try copies([file], in: folder).files[0])
            for control in [Control.contrast, .tint] {
                let one = try pixels(of: try copies([file], [file: PhotoAdjustments([control: 1])], in: folder).files[0])
                XCTAssertLessThan(meanDifference(zero, one), 1, "\(space) \(control)")
            }
        }
    }

    func testGreyPhotosCanBeAdjusted() throws {
        let folder = try folder()
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let file = try write(try XCTUnwrap(context.makeImage()), to: folder.appendingPathComponent("grey.png"))
        let plain = try copies([file], in: folder), lighter = try copies([file], [file: PhotoAdjustments([.exposure: 10])], in: folder)
        XCTAssertGreaterThan(Int(try pixels(of: lighter.files[0])[1]), Int(try pixels(of: plain.files[0])[1]) + 20)
        XCTAssertEqual(lighter.convertedSources, plain.convertedSources, "still said of the photo")
    }

    /// The contrast turns around the same lightness in the reduced preview and in the whole photo.
    func testThePreviewAndTheWholePhotoHaveTheSameLightness() throws {
        let file = try photo("large.png", in: try folder(), width: 3000, height: 2000)
        var whole = try ColorCorrectionService.loadSource(from: file), reduced = try ColorCorrectionService.loadSource(from: file, maxDimension: 1400)
        XCTAssertEqual(try ColorCorrectionService.convertToWorkingSpace(&whole), try ColorCorrectionService.convertToWorkingSpace(&reduced), accuracy: 0.15)
    }

    // MARK: Only the copies touched are made again

    func testTheGoodCopiesAreTakenOver() throws {
        let folder = try folder()
        let a = try photo("a.png", in: folder), b = try photo("b.png", in: folder), c = try photo("c.png", in: folder)
        let first = try copies([a, b, c], in: folder)
        // Told apart from a copy made again: the file taken over is this one, not a new conversion.
        try Data("a's copy".utf8).write(to: first.files[0])
        try FileManager.default.removeItem(at: first.files[2])
        let second = try copies([a, b, c], [b: some], reusing: [a: first.files[0], c: first.files[2]], in: folder)
        XCTAssertNotEqual(second.folder, first.folder)
        XCTAssertEqual(second.files.map(\.lastPathComponent), ["a_SELPHY.png", "b_SELPHY.png", "c_SELPHY.png"], "clean names")
        XCTAssertEqual(try Data(contentsOf: second.files[0]), Data("a's copy".utf8))
        XCTAssertNotEqual(try pixels(of: second.files[1]), try pixels(of: first.files[1]))
        XCTAssertEqual(try pixels(of: second.files[2]), try pixels(of: first.files[1]), "one that is gone is made again")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.files[1].path), "a print of the earlier copies can go on")
        // A photo that cannot be read any more: the copies on hand stay.
        try Data("not a photo".utf8).write(to: b)
        XCTAssertThrowsError(try copies([a, b, c], [b: PhotoAdjustments([.tint: 5])], reusing: [a: second.files[0], c: second.files[2]], in: folder))
        XCTAssertTrue(second.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    /// *Print* makes the copies to update first, often only one: cancelled while it is made, nothing must be printed after it.
    func testCancellingDuringTheOnlyCopyCancels() throws {
        let folder = try folder()
        let a = try photo("a.png", in: folder), b = try photo("b.png", in: folder)
        let first = try copies([a, b], in: folder)
        let sessions = { try FileManager.default.contentsOfDirectory(atPath: first.folder.deletingLastPathComponent().path).sorted() }
        let before = try sessions()
        let onHand: [[URL: URL]] = [[:], [a: first.files[0]]]
        for ready in onHand {
            var asked = 0
            XCTAssertThrowsError(try ColorCorrectionService.prepareCopies(
                from: ready.isEmpty ? [b] : [a, b], printerProfileURL: try profile(), intent: .perceptual, blackPointCompensation: true,
                adjustments: [b: some], reusing: ready, temporaryParent: folder,
                // Asked before each photo: *Cancel* comes once the last one has begun.
                shouldCancel: { asked += 1; return asked > (ready.isEmpty ? 1 : 2) })) { error in
                guard case ColorCorrectionService.CorrectionError.cancelled = error else { return XCTFail("\(error)") }
            }
            XCTAssertEqual(try sessions(), before, "nothing is left behind")
        }
        XCTAssertTrue(first.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "the copies on hand stay")
    }

    /// The copy to update of a photo left out of the print is not made now, and is not lost either.
    func testUpdatingKeepsTheCopiesOfThePhotosLeftOut() {
        let photos = ["good", "changed", "outGood", "outChanged", "outReset"].map { URL(fileURLWithPath: "/p/\($0).jpg") }
        let copies = photos.map { $0.appendingPathExtension("png") }
        let onHand = CopiesToMake(sources: photos, copies: copies, made: [photos[0]: some, photos[4]: some],
                                  now: [photos[0]: some, photos[1]: some, photos[3]: some], leftOut: Set(photos[2...]))
        XCTAssertEqual(onHand.ready, [photos[0]: copies[0], photos[2]: copies[2]])
        XCTAssertEqual(onHand.waiting.map(\.photo), [photos[3], photos[4]])
        XCTAssertEqual(onHand.waiting.map(\.copy), [copies[3], copies[4]])
        XCTAssertEqual(onHand.waiting.map(\.adjustments), [.none, some], "as each was made")
    }

    /// Typed text stands until the value is changed by something else (*Reset all*, *Paste*).
    func testWhatIsTypedStandsWhileItIsTheValue() {
        XCTAssertTrue(Control.contrast.isTyped("30", value: 30, before: 0))
        XCTAssertTrue(Control.contrast.isTyped("300", value: 100, before: 0), "brought back to the end")
        XCTAssertTrue(Control.contrast.isTyped("-", value: 12, before: 12), "not a number yet: the value there was")
        XCTAssertTrue(Control.exposure.isTyped("0,", value: 0, before: 5))
        XCTAssertFalse(Control.contrast.isTyped("30", value: 0, before: 0), "reset meanwhile")
        XCTAssertFalse(Control.contrast.isTyped("", value: 0, before: 12))
    }

    /// How a test sheet went is said by its own photo; what went wrong, whichever photo is on screen by then.
    func testAProblemWithATestSheetIsSaidAlsoNextToAnotherPhoto() {
        let a = URL(fileURLWithPath: "/p/a.jpg"), b = URL(fileURLWithPath: "/p/b.jpg")
        let queued = AdjustmentsPanel.Report(photo: a, message: .init(text: "In the queue.", kind: .success))
        let failed = AdjustmentsPanel.Report(photo: a, message: .init(text: "Printing failed.", kind: .error))
        XCTAssertEqual([queued.text(nextTo: a, in: [a, b]), queued.text(nextTo: b, in: [a, b])], ["In the queue.", nil])
        XCTAssertEqual([failed.text(nextTo: a, in: [a, b]), failed.text(nextTo: b, in: [a, b])], ["Printing failed.", "a.jpg: Printing failed."])
        XCTAssertNil(failed.text(nextTo: b, in: [b]), "taken off the list, nothing more is said of it")
    }

    // MARK: The preview while a slider moves

    func testASliderReadsThePhotoOnceAndKeepsNothing() throws {
        let file = try photo("a.png", in: try folder()), icc = try Data(contentsOf: try profile())
        let session = PreviewSession()
        _ = try session.makePreview(sourceURL: file, printerICC: icc, display: nil, options: options())
        var last: PreviewSession.LiveImages?
        for value in 1...20 {
            last = try session.liveImages(sourceURL: file, printerICC: icc, display: nil, options: options(PhotoAdjustments([.contrast: value, .vibrance: 30])),
                                          uncorrected: true, corrected: true)
        }
        XCTAssertEqual(session.decodes, 1)
        XCTAssertEqual(session.counters, .init(corrections: 1, transforms: 1, renders: 1), "the values in between are not kept")
        // The preview made when the slider stops is the image already on screen.
        let settled = try session.makePreview(sourceURL: file, printerICC: icc, display: nil, options: options(PhotoAdjustments([.contrast: 20, .vibrance: 30])))
        XCTAssertEqual(try pixels(settled.corrected), try pixels(try XCTUnwrap(last?.corrected)))
        XCTAssertEqual(try pixels(settled.uncorrected), try pixels(try XCTUnwrap(last?.uncorrected)))
        XCTAssertEqual(session.decodes, 1)
    }

    func testThePreviewFollowsAMovingSliderToItsLastValue() async throws {
        let folder = try folder()
        let file = try photo("a.png", in: folder), other = try photo("b.png", in: folder)
        let live = LivePreview(session: PreviewSession())
        live.source = LivePreview.Source(printerICC: try Data(contentsOf: try profile()), display: nil)
        func request(_ value: Int, _ photo: URL) -> LivePreview.Request {
            .init(photo: photo, options: options(PhotoAdjustments([.contrast: value])), uncorrected: false, corrected: true)
        }
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(condition())
        }
        for value in 1...50 {
            live.show(request(value, file))
            try await Task.sleep(for: .milliseconds(2))
        }
        try await wait { live.shown?.request == request(50, file) }
        XCTAssertGreaterThan(live.made, 0)
        XCTAssertLessThanOrEqual(live.made, 50)
        XCTAssertNil(live.shown?.images.uncorrected, "only what is on screen")
        // Back to what the full preview shows, with an image on its way: it must not come back.
        live.show(request(3, file))
        live.show(nil)
        XCTAssertNil(live.shown)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(live.shown)
        live.show(request(7, other))
        try await wait { live.shown?.request == request(7, other) }
    }

    /// A sheet with a frame takes longer to draw than a slider to move: drawings asked for meanwhile do not stop it, and the last
    /// one asked for is always drawn.
    func testDrawingsAskedForFasterThanMadeGoOnToTheLast() async throws {
        @MainActor final class Log {
            var drawn: [Int] = []
            var atOnce = 0
        }
        let line = NewestWaiting(), log = Log()
        for value in 1...40 {
            line.run {
                log.atOnce += 1
                XCTAssertEqual(log.atOnce, 1, "one at a time")
                try? await Task.sleep(for: .milliseconds(20))
                log.drawn.append(value)
                log.atOnce -= 1
            }
            try await Task.sleep(for: .milliseconds(3))
        }
        for _ in 0..<1000 where log.drawn.last != 40 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(log.drawn.last, 40)
        XCTAssertGreaterThan(log.drawn.count, 1, "some while the requests go on")
        XCTAssertEqual(log.drawn, log.drawn.sorted())
        line.run { log.drawn.append(41) }
        for _ in 0..<1000 where log.drawn.last != 41 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(log.drawn.last, 41, "and starts again")
    }

    // MARK: The test sheet

    func testTheVersionsOfATestSheet() {
        func values(_ kind: TestSheet.Kind, _ now: [Control: Int], _ control: Control) -> [Int] {
            TestSheet.versions(kind, around: PhotoAdjustments(now)).map { $0[control] }
        }
        XCTAssertEqual(values(.light, [:], .exposure), [-4, 0, 4, 8])
        XCTAssertEqual(values(.light, [.exposure: 15], .exposure), [3, 7, 11, 15])
        XCTAssertEqual(values(.light, [.exposure: -15], .exposure), [-15, -11, -7, -3])
        XCTAssertEqual(values(.temperature, [:], .temperature), [-50, 0, 50, 100])
        XCTAssertEqual(values(.temperature, [.temperature: 30], .temperature), [-70, -20, 30, 80])
        XCTAssertEqual(values(.both, [:], .exposure), [0, 4, 0, 4])
        XCTAssertEqual(values(.both, [:], .temperature), [0, 0, 50, 50])
        for kind in TestSheet.Kind.allCases {
            for exposure in -15...15 {
                for temperature in stride(from: -100, through: 100, by: 5) {
                    let now = PhotoAdjustments([.exposure: exposure, .temperature: temperature, .shadows: 20])
                    let versions = TestSheet.versions(kind, around: now)
                    XCTAssertEqual(Set(versions).count, 4)
                    XCTAssertTrue(versions.contains(now), "the photo as it is now is always one of them")
                    XCTAssertTrue(versions.allSatisfy { $0[.shadows] == 20 }, "the rest stays")
                }
            }
        }
    }

    /// Said under the number chosen: the photo no longer prints as on the sheet.
    func testATestSheetKnowsTheSettingsItWasMadeWith() throws {
        var test = TestSheet(kind: .light, versions: [], made: Date(), intent: RenderingIntent.relativeColorimetric.rawValue, profile: "p.icc",
                             blackPointCompensation: false)
        XCTAssertTrue(test.isMade(intent: .relativeColorimetric, blackPointCompensation: false, profile: "p.icc"))
        XCTAssertFalse(test.isMade(intent: .relativeColorimetric, blackPointCompensation: true, profile: "p.icc"))
        XCTAssertFalse(test.isMade(intent: .perceptual, blackPointCompensation: false, profile: "p.icc"))
        XCTAssertFalse(test.isMade(intent: .relativeColorimetric, blackPointCompensation: false, profile: "other.icc"))
        XCTAssertEqual(try JSONDecoder().decode(TestSheet.self, from: JSONEncoder().encode(test)), test)
        test.intent = RenderingIntent.perceptual.rawValue
        test.profile = BuiltInProfile.fileName
        XCTAssertTrue(test.isMade(intent: .perceptual, blackPointCompensation: true, profile: BuiltInProfile.fileName), "always on there")
        // One kept before the compensation was: read all the same, and nothing is said of what is not known.
        let older = Data(#"{"kind":"light","versions":[{"exposure":4}],"made":0,"intent":"relativeColorimetric","profile":"p.icc"}"#.utf8)
        let read = try JSONDecoder().decode(TestSheet.self, from: older)
        XCTAssertTrue(read.isMade(intent: .relativeColorimetric, blackPointCompensation: true, profile: "p.icc")
                      && read.isMade(intent: .relativeColorimetric, blackPointCompensation: false, profile: "p.icc"))
    }

    func testTheTestSheetStaysClearOfTheEdges() {
        for (width, height) in [(6000, 4000), (4000, 6000), (4000, 4000), (9000, 2000), (2000, 9000)] {
            let places = TestSheet.places(photoWidth: width, photoHeight: height)
            for box in places.photos + places.labels {
                XCTAssertGreaterThanOrEqual(min(box.x, box.y, places.width - box.x - box.width, places.height - box.y - box.height), 60, "\(width)x\(height)")
            }
            for photo in places.photos { XCTAssertEqual(Double(photo.width) / Double(photo.height), Double(width) / Double(height), accuracy: 0.02) }
        }
    }

    /// Each version on the sheet has the colours of the copy printed with those adjustments, whichever way the photo lies.
    func testTheTestSheetHasTheColoursOfThePrints() throws {
        let folder = try folder(), icc = try Data(contentsOf: try profile())
        for (width, height) in [(900, 600), (600, 900)] {
            let file = try photo("a.png", in: folder, width: width, height: height)
            let versions = TestSheet.versions(.both, around: PhotoAdjustments([.contrast: 20]))
            let labels = versions.map { TestSheet.label($0, .both) }
            XCTAssertEqual(labels[3], "+0.4 EV · Temperature +50")
            let (sheet, isAcross) = try TestSheet.make(photo: file, versions: versions, labels: labels, printerICC: icc, intent: .perceptual,
                                                       blackPointCompensation: true)
            XCTAssertEqual([sheet.width, sheet.height], [PrintRaster.postcardWidth, PrintRaster.postcardHeight])
            XCTAssertEqual(isAcross, width > height)
            let seen = isAcross ? PrintRaster.turnedClockwise(sheet) : sheet
            let places = TestSheet.places(photoWidth: width, photoHeight: height)
            for (version, place) in zip(versions, places.photos) {
                let copy = try pixels(of: try copies([file], [file: version], in: folder).files[0])
                let expected = try PrintRaster.resampled(.init(width: width, height: height, pixels: copy), width: place.width, height: place.height)
                for (x, y) in [(place.width / 4, place.height / 4), (place.width / 2, place.height / 2), (place.width * 3 / 4, place.height / 3)] {
                    for channel in 0..<3 {
                        XCTAssertEqual(Int(seen.pixels[((place.y + y) * seen.width + place.x + x) * 4 + channel]),
                                       Int(expected.pixels[(y * place.width + x) * 4 + channel]), accuracy: 3)
                    }
                }
            }
            let label = places.labels[0]
            XCTAssertTrue((0..<label.width * label.height).contains { seen.pixels[((label.y + $0 / label.width) * seen.width + label.x + $0 % label.width) * 4] < 100 },
                          "the number is written under the photo")
        }
    }

    func testATestSheetInTheQueueIsNotAPrintOfThePhoto() async throws {
        let folder = try folder()
        let suite = "selphy-adjust-\(UUID().uuidString)"
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = PrintRecordStore(folder: folder.appendingPathComponent("Records", isDirectory: true))
        let photo = folder.appendingPathComponent("a.jpg")
        defer { PhotoEdits.shared.clear(photo) }
        settings.checksWithScanner = true
        for withBorder in [false, true] {
            settings.printsWithBorder = withBorder
            let test = TestSheet(kind: .light, versions: TestSheet.versions(.light, around: .none), made: Date(), intent: "perceptual", profile: "p")
            let message = await PrintQueueModel(store: store).addTestSheet(of: photo, test, sheet: .init(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight),
                                                                           blackPointCompensation: true, printing: false, settings: settings, in: nil)
            XCTAssertEqual(message?.kind, .success)
            XCTAssertEqual(PhotoEdits.shared.testSheet(of: photo), test, "only the last one is remembered")
            let record = try XCTUnwrap(store.queue.last)
            XCTAssertEqual(record.withBorder, withBorder ? true : nil)
            XCTAssertNil(record.photoPrism)
            XCTAssertNil(record.scanCheck)
            XCTAssertTrue(settings.checksWithScanner, "left for the photos")
        }
        PhotoEdits.shared.clear(photo)
        XCTAssertNil(PhotoEdits.shared.testSheet(of: photo))
    }

    // MARK: Sheets, queue and history

    func testTheSmallPhotosOfTheSheetsAreAdjusted() throws {
        let file = try photo("a.png", in: try folder(), space: CGColorSpace.displayP3, width: 900, height: 600)
        let cache = ThumbnailCache()
        let plain = try XCTUnwrap(cache.thumbnail(url: file, maxPixel: 400))
        let adjusted = try XCTUnwrap(cache.thumbnail(url: file, maxPixel: 400, adjustments: some))
        XCTAssertEqual([adjusted.width, adjusted.height], [plain.width, plain.height])
        XCTAssertGreaterThan(meanDifference(try pixels(plain), try pixels(adjusted)), 3)
        XCTAssertTrue(try XCTUnwrap(cache.thumbnail(url: file, maxPixel: 400)) === plain, "each kept under its own name")
        // A change too small to see: the same picture, the right way up.
        let nearly = try XCTUnwrap(cache.thumbnail(url: file, maxPixel: 400, adjustments: PhotoAdjustments([.tint: 1])))
        XCTAssertLessThan(meanDifference(try pixels(plain), try pixels(nearly)), 3)
    }

    /// The scanner's reference for each area is the photo as adjusted, not the file.
    func testTheScannerCheckExpectsTheAdjustedPhoto() throws {
        let folder = try folder(), icc = try Data(contentsOf: try profile())
        let file = try photo("a.png", in: folder, width: 900, height: 600), dark = PhotoAdjustments([.exposure: -15])
        var expected: [Double] = []
        for adjustments in [PhotoAdjustments.none, dark] {
            let copy = try copies([file], [file: adjustments], in: folder).files[0]
            let picture = try XCTUnwrap(Thumbnail.make(url: copy, maxPixel: 1800))
            let area = SheetPaper.borderless.area
            let raster = try PrintImageView.makeRaster(places: [picture], layout: .one, fit: .fit, position: .centre, decoration: SheetDecoration(), area: area)
            let check = try ScanCheckAnalysis.prepare(raster: raster, area: area, originals: [file], adjustments: [file: adjustments], layout: .one,
                                                      fit: .fit, position: .centre, decoration: SheetDecoration(), printerICC: icc)
            let lightness = check.areas.compactMap { area in area.original.map { abs($0[0] - area.expected[0]) } }
            XCTAssertFalse(lightness.isEmpty)
            expected.append(lightness.reduce(0, +) / Double(max(1, lightness.count)))
        }
        XCTAssertEqual(expected[1], expected[0], accuracy: 6, "as close to the print as without adjustments")
    }

    func testTheHistorySaysTheAdjustments() throws {
        func record(_ adjustments: [PhotoAdjustments]?) -> PrintRecord {
            PrintRecord(title: "a", photos: ["a.jpg", "b.jpg"], intent: "perceptual", blackPointCompensation: true, profile: "p", layout: 2, fit: "fit",
                        printer: "", paper: "", area: SheetPaper.borderless.area, created: Date(timeIntervalSince1970: 0), state: .queued,
                        adjustments: adjustments)
        }
        let one = PhotoAdjustments([.exposure: 3, .contrast: -25])
        XCTAssertTrue(record([one, one]).settingsSummary.hasSuffix("adjusted: Exposure +0.3 EV, Contrast \u{2212}25"), record([one, one]).settingsSummary)
        XCTAssertTrue(record([one, .none]).settingsSummary.hasSuffix("adjusted photos"))
        XCTAssertFalse(record(nil).settingsSummary.contains("adjusted"))
        let mixed = record([one, .none])
        XCTAssertEqual(try JSONDecoder().decode(PrintRecord.self, from: JSONEncoder().encode(mixed)), mixed)
    }

    func testASheetInTheQueueKnowsThatItsPhotoChanged() {
        let edits = PhotoEdits(), sheet = UUID(), a = URL(fileURLWithPath: "/p/a.jpg"), b = URL(fileURLWithPath: "/p/b.jpg")
        edits.set(some, for: a)
        edits.noteQueued(sheet, [a: some, b: .none])
        XCTAssertFalse(edits.changed(sinceQueued: sheet))
        edits.set(5, of: .tint, for: b)
        XCTAssertTrue(edits.changed(sinceQueued: sheet))
        edits.set(0, of: .tint, for: b)
        XCTAssertFalse(edits.changed(sinceQueued: sheet))
        edits.clear(a)
        XCTAssertFalse(edits.changed(sinceQueued: sheet), "out of the list is not adjusted again")
        XCTAssertFalse(edits.changed(sinceQueued: UUID()))
    }

    // MARK: The other windows

    func testTheStatisticsAreOfTheAdjustedPhoto() throws {
        let file = try photo("a.png", in: try folder()), icc = try Data(contentsOf: try profile())
        let store = AnalysisStore()
        func entry(_ adjustments: PhotoAdjustments) -> AnalysisStore.Entry {
            store.entries(url: file, printerICC: icc, profileDigest: ContentDigest.of(icc), intents: [.perceptual], blackPointCompensation: true,
                          adjustments: adjustments)[0]
        }
        let plain = entry(.none), dark = entry(PhotoAdjustments([.exposure: -15]))
        XCTAssertNotEqual(plain, dark)
        XCTAssertEqual(entry(.none), plain)
        XCTAssertEqual(store.analysedPhotos, 2)
    }

    /// Adjusting one photo leaves the rows of the others on screen: the list is not emptied at each stop of a slider.
    func testAdjustingAPhotoReplacesOnlyItsRow() async throws {
        let folder = try folder(), icc = try Data(contentsOf: try profile())
        let photos = try ["a.png", "b.png", "c.png"].map { try photo($0, in: folder) }
        let model = StatisticsModel(store: AnalysisStore())
        func load(_ photos: [URL], _ adjustments: [URL: PhotoAdjustments], intent: RenderingIntent = .perceptual) async {
            await model.loadRows(photos: photos, printerICC: icc, profileDigest: ContentDigest.of(icc), intent: intent, blackPointCompensation: true,
                                 adjustments: adjustments)
        }
        await load(photos, [:])
        let before = model.rows
        XCTAssertEqual(before.map(\.url), photos)
        // Stopped at once: the rows are still all there.
        let stopped = Task { await load(photos, [photos[1]: PhotoAdjustments([.exposure: -10])]) }
        stopped.cancel()
        await stopped.value
        XCTAssertEqual(model.rows.map(\.url), photos)
        await load(photos, [photos[1]: PhotoAdjustments([.exposure: -15])])
        XCTAssertEqual(model.rows.map(\.url), photos)
        XCTAssertEqual([model.rows[0], model.rows[2]], [before[0], before[2]])
        XCTAssertNotEqual(model.rows[1], before[1])
        XCTAssertEqual(model.statistics[photos[1]], model.rows[1].statistics)
        XCTAssertEqual(model.done, 3)
        // Another list, other settings: from the beginning.
        await load([photos[2], photos[0]], [:], intent: .saturation)
        XCTAssertEqual(model.rows.map(\.url), [photos[2], photos[0]])
        XCTAssertEqual(Set(model.statistics.keys), [photos[0], photos[2]])
    }

    func testTheFullScreenLayersAreAdjusted() throws {
        let file = try photo("a.png", in: try folder()), icc = try Data(contentsOf: try profile())
        let session = PreviewSession()
        var layers: [PreviewSession.FullLayer: CGImage] = [:]
        for adjustments in [PhotoAdjustments.none, some] {
            layers = [:]
            try session.fullResolutionLayers(sourceURL: file, printerICC: icc, display: nil, options: options(adjustments),
                                             order: [.original, .corrected, .uncorrected]) { layers[$0] = $1 }
        }
        let preview = try PreviewSession().makePreview(sourceURL: file, printerICC: icc, display: nil, options: options(some))
        XCTAssertEqual(try pixels(try XCTUnwrap(layers[.corrected])), try pixels(preview.corrected))
        XCTAssertEqual(try pixels(try XCTUnwrap(layers[.uncorrected])), try pixels(preview.uncorrected))
        XCTAssertEqual(try pixels(try XCTUnwrap(layers[.original])), try pixels(preview.original))
    }
}
