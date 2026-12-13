import CoreGraphics
import XCTest
@testable import SELPHYCP1500Print

/// Frames chosen from pictures, and a frame of its own for single photos of a sheet (1.2).
final class FrameChoiceTests: XCTestCase {
    private let postcard = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)

    private func photo(width: Int, height: Int) -> PrintRaster.Bitmap {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                pixels[i] = UInt8(x * 255 / max(1, width - 1))
                pixels[i + 1] = UInt8(y * 255 / max(1, height - 1))
                pixels[i + 2] = UInt8((x * 7 + y * 13) % 256)
            }
        }
        return PrintRaster.Bitmap(width: width, height: height, pixels: pixels)
    }

    private func rgb(_ bitmap: PrintRaster.Bitmap, _ x: Int, _ y: Int) -> [UInt8] {
        let i = (y * bitmap.width + x) * 4
        return Array(bitmap.pixels[i..<i + 3])
    }

    private func rgb(_ hex: Int) -> [UInt8] {
        [UInt8((hex >> 16) & 0xFF), UInt8((hex >> 8) & 0xFF), UInt8(hex & 0xFF)]
    }

    // MARK: Parts of the sheet

    func testThePartsOfASheetTileItAndHoldTheirPlaces() {
        for layout in SheetLayout.allCases {
            for spacing in [PrintRaster.Spacing.standard, PrintRaster.Spacing(between: 0, edge: 24), PrintRaster.Spacing(between: 117, edge: 118)] {
                let cells = PrintRaster.cells(for: layout, width: postcard.width, height: postcard.height, spacing: spacing)
                let parts = PrintRaster.regions(of: cells, width: postcard.width, height: postcard.height)
                XCTAssertEqual(parts.count, cells.count)
                XCTAssertEqual(parts.reduce(0) { $0 + $1.width * $1.height }, postcard.width * postcard.height, "\(layout) \(spacing): whole sheet")
                for (part, cell) in zip(parts, cells) {
                    let p = CGRect(x: part.x, y: part.y, width: part.width, height: part.height)
                    XCTAssertTrue(p.contains(CGRect(x: cell.x, y: cell.y, width: cell.width, height: cell.height)), "\(layout): place in its part")
                }
                for i in parts.indices {
                    for j in parts.indices where j > i {
                        let a = CGRect(x: parts[i].x, y: parts[i].y, width: parts[i].width, height: parts[i].height)
                        let b = CGRect(x: parts[j].x, y: parts[j].y, width: parts[j].width, height: parts[j].height)
                        XCTAssertTrue(a.intersection(b).isEmpty || a.intersection(b).width * a.intersection(b).height == 0,
                                      "\(layout): parts \(i) and \(j) do not overlap")
                    }
                }
            }
        }
    }

    // MARK: A frame of its own

    func testAPlaceTakesItsOwnFrameOrTheOneOfAll() {
        var decoration = SheetDecoration(style: .film)
        decoration.styles = [nil, .stamp]
        XCTAssertEqual(decoration.style(at: 0), .film)
        XCTAssertEqual(decoration.style(at: 1), .stamp)
        XCTAssertEqual(decoration.style(at: 3), .film, "missing: the frame of all")
        XCTAssertEqual(decoration.forPlace(1).style, .stamp)
        XCTAssertTrue(decoration.forPlace(1).styles.isEmpty)
        XCTAssertFalse(decoration.isUniform(places: 2))
        XCTAssertTrue(decoration.isUniform(places: 1))
        XCTAssertFalse(SheetDecoration(style: .plain, styles: [nil, .film]).isPlain, "one framed photo frames the sheet")
        XCTAssertTrue(SheetDecoration(style: .plain, styles: [.plain, nil]).isPlain)
    }

    func testOwnFramesLikeTheFrameOfAllMakeTheSameSheet() throws {
        let source = photo(width: 600, height: 400)
        var same = SheetDecoration(style: .film)
        same.styles = [.film, nil]
        XCTAssertEqual(try PrintRaster.renderDecorated(places: [source, source], layout: .two, area: postcard, fit: .fit, decoration: same),
                       try PrintRaster.renderDecorated(places: [source, source], layout: .two, area: postcard, fit: .fit,
                                                       decoration: SheetDecoration(style: .film)))
    }

    func testEachPhotoOfASheetHasItsOwnFrameAndBackground() throws {
        let source = photo(width: 600, height: 400)
        var decoration = SheetDecoration(style: .film)
        decoration.styles = [nil, .stampPostmark]
        let sheet = try PrintRaster.renderDecorated(places: [source, source], layout: .two, area: postcard, fit: .fit, decoration: decoration)
        let film = try XCTUnwrap(SheetStyle.film.design.backdrop), stamp = try XCTUnwrap(SheetStyle.stampPostmark.design.backdrop)
        // The portrait sheet holds the two places one above the other: each half has its colour.
        XCTAssertEqual(rgb(sheet, 3, 3), rgb(film), "top: the film's background")
        XCTAssertEqual(rgb(sheet, postcard.width - 4, postcard.height - 4), rgb(stamp), "bottom: the stamp's background")
        // Each place is exactly its own frame around its photo.
        let cells = PrintRaster.cells(for: .two, width: postcard.width, height: postcard.height)
        for (index, cell) in cells.enumerated() {
            let painter = SheetPainter(decoration: decoration.forPlace(index), layout: .two)
            let framed = try painter.framedCell(photo: source, cell: cell, texts: SheetTexts(), index: index)
            var differences = 0
            for y in 0..<cell.height {
                for x in 0..<cell.width where rgb(framed, x, y) != rgb(sheet, cell.x + x, cell.y + y) { differences += 1 }
            }
            XCTAssertEqual(differences, 0, "place \(index)")
        }
        // A plain photo beside a framed one: whole, on white.
        decoration.styles = [.plain, nil]
        let mixed = try PrintRaster.renderDecorated(places: [source, source], layout: .two, area: postcard, fit: .fit, decoration: decoration)
        XCTAssertEqual(rgb(mixed, 3, 3), [255, 255, 255])
        XCTAssertEqual(rgb(mixed, postcard.width - 4, postcard.height - 4), rgb(film))
    }

    func testOnePhotoWithoutAFrameOfItsOwnPrintsLikeWithoutFrames() throws {
        let source = photo(width: 600, height: 400)
        let image = try PrintRaster.image(from: source)
        var decoration = SheetDecoration(style: .film)
        decoration.styles = [.plain]
        for position in [CropPosition.centre, CropPosition(x: 0.1, y: 0.8)] {
            let printed = try PrintImageView.makeRaster(places: [image], layout: .one, fit: .fill, position: position,
                                                        decoration: decoration, area: postcard)
            let plain = try PrintImageView.makeRaster(places: [image], layout: .one, fit: .fill, position: position,
                                                      decoration: SheetDecoration(), area: postcard)
            XCTAssertEqual(printed, plain, "Fill and its crop, as the preview shows")
        }
        // Its own frame on the frame of all: framed, as before.
        decoration.styles = [.mat]
        XCTAssertNotEqual(try PrintImageView.makeRaster(places: [image], layout: .one, fit: .fill, position: .centre,
                                                        decoration: decoration, area: postcard),
                          try PrintImageView.makeRaster(places: [image], layout: .one, fit: .fill, position: .centre,
                                                        decoration: SheetDecoration(), area: postcard))
    }

    func testAPlacesPictureDependsOnItsOwnFrameOnly() {
        var decoration = SheetDecoration(style: .film, texts: [SheetTexts(caption: "a"), SheetTexts(caption: "b")])
        decoration.styles = [nil, .stamp]
        let place = SheetsLayoutView.placeOnly(decoration, 1)
        XCTAssertEqual(place.style, .stamp)
        XCTAssertTrue(place.texts.isEmpty, "another photo's caption does not redraw this place")
    }

    // MARK: Choosing

    @MainActor
    func testAPhotosOwnFrameIsKeptUntilItIsTheFrameOfAllAgain() {
        let frames = PhotoFrames()
        let a = URL(fileURLWithPath: "/tmp/a.jpg"), b = URL(fileURLWithPath: "/tmp/b.jpg")
        XCTAssertEqual(frames.style(for: a, default: .mat), .mat)
        frames.set(.film, for: a, common: .mat)
        XCTAssertEqual(frames.style(for: a, default: .mat), .film)
        XCTAssertEqual(frames.ownStyle(for: a), .film)
        XCTAssertNil(frames.ownStyle(for: b))
        XCTAssertTrue(frames.hasOwnFrames)
        frames.set(.mat, for: a, common: .mat)
        XCTAssertNil(frames.ownStyle(for: a), "the frame of all: no frame of its own")
        frames.set(.film, for: a, common: .mat)
        frames.set(.plain, for: b, common: .mat)
        XCTAssertEqual(frames.style(for: b, default: .mat), .plain, "no frame is a choice of its own")
        frames.clear(a)
        XCTAssertNil(frames.ownStyle(for: a))
        frames.clearAll()
        XCTAssertFalse(frames.hasOwnFrames)
        XCTAssertNil(frames.ownStyle(for: nil))
    }

    func testADraggedFrameIsToldFromADraggedPhoto() {
        for style in SheetStyle.allCases {
            XCTAssertEqual(FrameDrag.style(from: FrameDrag.payload(style)), style)
        }
        XCTAssertNil(FrameDrag.style(from: "3"), "a photo's place")
        XCTAssertNil(FrameDrag.style(from: "frame:nothing"))
        XCTAssertNil(Int(FrameDrag.payload(.film)), "not taken for a place")
    }

    func testTheFramePicturesAreSmallSheets() throws {
        for style in [SheetStyle.plain, .film, .calendar, .stampPostmark] {
            var decoration = SheetDecoration(style: style, texts: [FrameIcons.sampleTexts(.italian)], language: .italian)
            decoration.calendarYear = 2027
            let icon = try XCTUnwrap(FrameIcons.makeIcon(decoration), "\(style)")
            XCTAssertEqual(max(icon.width, icon.height), 240)
            if style == .calendar {
                XCTAssertLessThan(icon.width, icon.height, "the calendar stays upright")
            } else {
                XCTAssertGreaterThan(icon.width, icon.height, "held the way the landscape photo lies")
            }
        }
        // Around a portrait photo of one's own, the sheet stays upright.
        let portrait = try XCTUnwrap(PrintRaster.image(from: photo(width: 200, height: 300)))
        let upright = try XCTUnwrap(FrameIcons.makeIcon(SheetDecoration(style: .film), photo: portrait))
        XCTAssertLessThan(upright.width, upright.height)
    }

    func testThePicturesDrawnTogetherAreThePicturesDrawnOneByOne() throws {
        let decoration = SheetDecoration(texts: [FrameIcons.sampleTexts(.english)], calendarYear: 2027, calendarMonth: 3,
                                         greetingYear: 2026, language: .english)
        let picture = try PrintRaster.image(from: photo(width: 400, height: 267))
        let together = FrameIcons.makeIcons(decoration, photo: picture)
        XCTAssertEqual(Set(together.keys), Set(SheetStyle.allCases))
        for style in [SheetStyle.plain, .film, .birthday] {
            var one = decoration
            one.style = style
            let alone = try XCTUnwrap(FrameIcons.makeIcon(one, photo: picture))
            XCTAssertEqual(try PrintRaster.bitmap(from: try XCTUnwrap(together[style])), try PrintRaster.bitmap(from: alone), "\(style)")
        }
    }

    func testOnlyTypingWaitsForAPause() {
        let drawn = SheetDecoration(style: .polaroid, texts: [SheetTexts(caption: "Sea")])
        var typed = drawn
        typed.texts = [SheetTexts(caption: "Seas")]
        XCTAssertTrue(typed.differsOnlyInTexts(from: drawn))
        var chosen = drawn
        chosen.style = .film
        XCTAssertFalse(chosen.differsOnlyInTexts(from: drawn), "a frame chosen is drawn at once")
        chosen.texts = typed.texts
        XCTAssertFalse(chosen.differsOnlyInTexts(from: drawn))
        XCTAssertFalse(drawn.differsOnlyInTexts(from: drawn), "nothing changed")
    }

    func testOneClockwiseTurnIsThreeTurns() {
        let bitmap = photo(width: 37, height: 23)
        let once = PrintRaster.turnedClockwise(bitmap)
        XCTAssertEqual(once.width, 23)
        XCTAssertEqual(once.height, 37)
        XCTAssertEqual(once, PrintRaster.turned(PrintRaster.turned(PrintRaster.turned(bitmap))))
        XCTAssertEqual(PrintRaster.turned(once), bitmap)
    }

    func testPicturesNoLongerWantedAreNotDrawn() throws {
        let picture = try PrintRaster.image(from: photo(width: 300, height: 200))
        let stop = StopFlag()
        XCTAssertFalse(stop.isRaised)
        stop.raise()
        XCTAssertTrue(stop.isRaised)
        XCTAssertTrue(FrameIcons.makeIcons(SheetDecoration(), photo: picture, stop: stop).isEmpty)
    }

    func testBackgroundWorkIsToldWhenItsCallerIsCancelled() async {
        let started = StopFlag()
        let task = Task {
            await Background.run(priority: .utility) { stop -> Bool in
                started.raise()
                let limit = Date().addingTimeInterval(10)
                while !stop.isRaised && Date() < limit { usleep(1_000) }
                return stop.isRaised
            }
        }
        while !started.isRaised { try? await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        let told = await task.value
        XCTAssertTrue(told)
    }

    @MainActor
    func testTheViewsDoNotReadADateUntilItIsLoaded() async {
        let captions = PhotoCaptions.shared
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-photo-\(UUID().uuidString).jpg")
        XCTAssertNil(captions.knownDate(for: missing))
        XCTAssertNil(captions.shownTexts(for: missing).date)
        XCTAssertNil(captions.knownDate(for: missing), "shownTexts must not read the date")
        await captions.loadDates(for: [missing])
        let known = captions.knownDate(for: missing)
        XCTAssertNotNil(known, "read")
        XCTAssertNil(known ?? nil, "the file has no date")
    }

    func testEveryFrameHasADrawing() throws {
        var images: [Data] = []
        for style in SheetStyle.allCases {
            let image = try XCTUnwrap(FrameDrawings.image(style), "\(style)")
            XCTAssertEqual(image.width, Int(FrameDrawings.size.width))
            XCTAssertEqual(image.height, Int(FrameDrawings.size.height))
            let bitmap = try PrintRaster.bitmap(from: image)
            images.append(Data(bitmap.pixels))
            // The same drawing every time (the confetti have a fixed seed).
            XCTAssertEqual(try PrintRaster.bitmap(from: try XCTUnwrap(FrameDrawings.image(style))), bitmap, "\(style)")
        }
        XCTAssertEqual(Set(images).count, images.count, "every frame has a drawing of its own")
        XCTAssertEqual(FrameThumbnailStyle.allCases.count, 2)
    }

    @MainActor
    func testThePictureStyleIsRememberedAndPhotoByDefault() throws {
        let suite = "FrameChoiceTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, builtInProfile: nil)
        XCTAssertEqual(settings.frameThumbnails, .photo)
        settings.frameThumbnails = .drawing
        XCTAssertEqual(AppSettings(defaults: defaults, builtInProfile: nil).frameThumbnails, .drawing)
    }

    // MARK: History

    private func record(frame: String?, frames: [String]?) -> PrintRecord {
        PrintRecord(title: "Sheet", photos: ["a.jpg", "b.jpg"], intent: RenderingIntent.perceptual.rawValue, blackPointCompensation: true,
                    profile: "p.icc", layout: 2, fit: PrintFit.fit.rawValue, printer: "Canon SELPHY CP1500",
                    paper: PrinterSetup.borderlessPostcard, area: .init(x: 0, y: 0, width: 59, height: 87), created: Date(), state: .sent,
                    sent: Date(), frame: frame, gapBetween: 2, gapEdge: 2, frames: frames)
    }

    func testTheHistoryNamesEveryFrameOnce() throws {
        XCTAssertEqual(record(frame: "film", frames: nil).frameStyles, [.film])
        XCTAssertEqual(record(frame: "plain", frames: nil).frameStyles, [])
        XCTAssertEqual(record(frame: nil, frames: nil).frameStyles, [])
        XCTAssertEqual(record(frame: "film", frames: ["stamp", "film", "stamp", "plain"]).frameStyles, [.stamp, .film])
        let summary = record(frame: "film", frames: ["stamp", "film"]).settingsSummary
        XCTAssertTrue(summary.contains(SheetStyle.stamp.title) && summary.contains(SheetStyle.film.title), summary)
        // Kept and read back; a record written before 1.2's own frames has none.
        let data = try JSONEncoder().encode(record(frame: "film", frames: ["stamp", "film"]))
        XCTAssertEqual(try JSONDecoder().decode(PrintRecord.self, from: data).frames, ["stamp", "film"])
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: try JSONEncoder().encode(record(frame: "film", frames: nil))) as? [String: Any])
        old["frames"] = nil
        let decoded = try JSONDecoder().decode(PrintRecord.self, from: try JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(decoded.frames)
        XCTAssertEqual(decoded.frameStyles, [.film])
    }
}
