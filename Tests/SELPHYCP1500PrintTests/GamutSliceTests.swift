import AppKit
import XCTest
@testable import SELPHYCP1500Print

final class GamutSliceTests: XCTestCase {
    private func realProfile() throws -> Data {
        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"] else {
            throw XCTSkip("Set SELPHY_TEST_PRINTER_PROFILE to run real-profile tests.")
        }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    func testHueDistanceWrapsAround() {
        XCTAssertEqual(hueDistance(350, 10), 20, accuracy: 1e-9)
        XCTAssertEqual(hueDistance(10, 350), 20, accuracy: 1e-9)
        XCTAssertEqual(hueDistance(0, 180), 180, accuracy: 1e-9)
        XCTAssertEqual(hueDistance(90, 90), 0, accuracy: 1e-9)
        XCTAssertEqual(Lab3(l: 50, a: 0, b: -20).hue, 270, accuracy: 1e-4)
        XCTAssertEqual(Lab3(l: 50, a: -20, b: 0).hue, 180, accuracy: 1e-4)
    }

    /// A surface with points only at hue 0 (positive a*) and hue 90 (positive b*).
    private var synthetic: GamutSurface {
        GamutSurface(labs: [
            10, 0, 0,  95, 0, 0,          // black and white
            30, 20, 0,  50, 60, 0,  70, 30, 0,   // hue 0: most saturated at L* 50
            50, 0, 40,                    // hue 90
        ])
    }

    func testTheSliceIsTheLargestChromaPerLightnessAtThatHue() throws {
        let slice = HueSlice(surface: synthetic, hue: 0)
        XCTAssertEqual(slice.boundary.first, LightnessChroma(l: 10, c: 0), "from the darkest point")
        XCTAssertEqual(slice.boundary.last, LightnessChroma(l: 95, c: 0), "to the lightest")
        XCTAssertEqual(slice.boundary.map(\.l), slice.boundary.map(\.l).sorted(), "in order of lightness")
        XCTAssertEqual(slice.maximumChroma, 60)
        XCTAssertFalse(slice.boundary.contains { $0.c == 40 }, "points of another hue are not part of it")
        XCTAssertEqual(try XCTUnwrap(slice.chroma(atLightness: 40)), 40, accuracy: 1e-9, "linear between 30 (C 20) and 50 (C 60)")
        XCTAssertNil(slice.chroma(atLightness: 5), "darker than the darkest point")
        XCTAssertTrue(slice.isOutside(LightnessChroma(l: 50, c: 70)))
        XCTAssertFalse(slice.isOutside(LightnessChroma(l: 50, c: 55)))
        XCTAssertTrue(slice.isOutside(LightnessChroma(l: 99, c: 0)), "lighter than the paper")
        XCTAssertEqual(HueSlice(surface: synthetic, hue: 90).maximumChroma, 40)
        XCTAssertEqual(HueSlice(surface: synthetic, hue: 359).maximumChroma, 60, "the window wraps around 0°")
    }

    func testTheEdgesOfTheCubeAreSampledDensely() {
        let edges = GamutOutline.cubeEdges(steps: 9)
        XCTAssertEqual(edges.count, 9 * 4 * 3 * 3, "twelve edges (each corner pair counted per axis)")
        for i in stride(from: 0, to: edges.count, by: 3) {
            let point: [UInt16] = [edges[i], edges[i + 1], edges[i + 2]]
            let atLimit = point.filter { $0 == 0 || $0 == 65535 }.count
            XCTAssertGreaterThanOrEqual(atLimit, 2, "every point has two channels at 0 or full")
        }
        XCTAssertEqual(GamutSurface.samples().count, GamutOutline.cubeSurface(steps: GamutSurface.steps).count
                       + GamutOutline.cubeEdges(steps: 513).count)
    }

    func testTheSRGBSliceReachesItsPrimaries() {
        // sRGB red near h 40 (C* about 104 at L* 54), blue near h 306 (C* about 131 at L* 29).
        let red = HueSlice(surface: .sRGB, hue: 40)
        XCTAssertGreaterThan(red.maximumChroma, 90)
        let blue = HueSlice(surface: .sRGB, hue: 306)
        XCTAssertGreaterThan(blue.maximumChroma, 110)
        let peak = try? XCTUnwrap(blue.boundary.max { $0.c < $1.c })
        XCTAssertLessThan(peak?.l ?? 100, 45, "the blue primary is dark")
        XCTAssertEqual(GamutSurface.sRGB.outline.chroma(atHue: 40), GamutOutline.sRGB.chroma(atHue: 40), accuracy: 8)
    }

    func testThePrinterSliceIsInsideSRGBInTheBlues() throws {
        let printer = try XCTUnwrap(GamutSurface.printer(icc: try realProfile()))
        let slice = HueSlice(surface: printer, hue: 300)
        XCTAssertLessThan(slice.maximumChroma, HueSlice(surface: .sRGB, hue: 300).maximumChroma)
        XCTAssertGreaterThan(slice.maximumChroma, 20)
        XCTAssertGreaterThan(slice.boundary.count, 10, "a boundary with enough points to draw")
        XCTAssertGreaterThan(slice.boundary.first?.l ?? 0, 0, "paper-relative: the printer's black is above L* 0")
    }

    func testTheSelectionTakesItsHueAndRegionAndNeverGreys() {
        var selection = GamutSelection(hue: 5, halfWidth: 10)
        XCTAssertTrue(selection.contains(Lab3(l: 50, a: 30, b: -1)), "hue 358: within 10° of 5° across 0°")
        XCTAssertFalse(selection.contains(Lab3(l: 50, a: 0, b: 30)), "hue 90")
        XCTAssertFalse(selection.contains(Lab3(l: 50, a: 2, b: 0)), "a grey has no hue")
        selection.region = .init(lightness: 40...60, chroma: 20...40)
        XCTAssertTrue(selection.contains(Lab3(l: 50, a: 30, b: 0)))
        XCTAssertFalse(selection.contains(Lab3(l: 70, a: 30, b: 0)), "too light for the region")
        XCTAssertFalse(selection.contains(Lab3(l: 50, a: 50, b: 0)), "too saturated for the region")
        XCTAssertTrue(selection.summary.contains("5°"))
    }

    /// 4 x 2 pixels: four reds (hues around 0°), two greys, a blue and a green; uncorrected predictions present.
    private var maps: PixelMaps {
        PixelMaps(width: 4, height: 2, deltaE: Array(repeating: 1, count: 8),
                  intendedLab: [50, 60, 0,  40, 30, 2,  50, 2, 0,  30, 0, -50,
                                60, 50, 1,  70, 0, 0,  50, -40, 0,  50, 45, -1],
                  predictedLab: Array(repeating: [Float(50), 40, 0], count: 8).flatMap { $0 },
                  uncorrectedLab: Array(repeating: [Float(45), 20, 0], count: 8).flatMap { $0 })
    }

    func testTheSliceSampleHasTheSectorsColoursAndWhereTheyGo() throws {
        let points = SlicePoint.sample(maps, selection: GamutSelection(hue: 0, halfWidth: 8))
        XCTAssertEqual(points.count, 4, "the reds only: not the greys, the blue or the green")
        let first = try XCTUnwrap(points.first)
        XCTAssertEqual(first.intended, Lab3(l: 50, a: 60, b: 0))
        XCTAssertEqual(first.corrected, Lab3(l: 50, a: 40, b: 0))
        XCTAssertEqual(first.uncorrected, Lab3(l: 45, a: 20, b: 0))
        XCTAssertTrue(first.dull, "C* 60 printed at 40")
        var withRegion = GamutSelection(hue: 0, halfWidth: 8)
        withRegion.region = .init(lightness: 0...45, chroma: 0...100)
        XCTAssertEqual(SlicePoint.sample(maps, selection: withRegion).count, 4, "the slice shows the whole sector; the region only marks")
        XCTAssertEqual(SlicePoint.sample(maps, selection: GamutSelection(hue: 0, halfWidth: 8), limit: 2).count, 2)
        let none = PixelMaps(width: 1, height: 1, deltaE: [1], intendedLab: [50, 60, 0], predictedLab: [50, 40, 0])
        XCTAssertNil(SlicePoint.sample(none, selection: GamutSelection(hue: 0)).first?.uncorrected, "no uncorrected map: no arrow")
    }

    func testTheMaskDimsEverythingButTheSelection() throws {
        var selection = GamutSelection(hue: 0, halfWidth: 8)
        selection.region = .init(lightness: 45...65, chroma: 40...70)
        let (image, share) = GamutSelectionMask.make(maps, selection: selection)
        XCTAssertEqual(share, 3.0 / 8.0, accuracy: 1e-9, "L 50 C 60, L 60 C 50 and L 50 C 45")
        let mask = try XCTUnwrap(image)
        XCTAssertEqual(mask.width, 4)
        XCTAssertEqual(mask.height, 2)
        let data = try XCTUnwrap(mask.dataProvider?.data as Data?)
        XCTAssertEqual(data[3], 0, "first pixel selected: left clear")
        XCTAssertEqual(data[4 * 3 + 3], GamutSelectionMask.dimmed.a, "the blue is dimmed")
        XCTAssertEqual(GamutSelectionMask.make(PixelMaps(width: 0, height: 0, deltaE: [], intendedLab: [], predictedLab: []),
                                               selection: selection).share, 0)
    }

    func testAClickInThePlotPicksTheHue() throws {
        let size = CGSize(width: 200, height: 200)
        XCTAssertNil(GamutPlotView.hue(at: CGPoint(x: 101, y: 100), size: size, extent: 100), "the centre: greys")
        XCTAssertEqual(try XCTUnwrap(GamutPlotView.hue(at: CGPoint(x: 180, y: 100), size: size, extent: 100)), 0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(GamutPlotView.hue(at: CGPoint(x: 100, y: 20), size: size, extent: 100)), 90, accuracy: 1e-9, "up is +b*")
        XCTAssertEqual(try XCTUnwrap(GamutPlotView.hue(at: CGPoint(x: 100, y: 180), size: size, extent: 100)), 270, accuracy: 1e-9)
    }

    @MainActor
    func testClearingTheHighlightRemovesSelectionAndMask() throws {
        let highlight = GamutHighlight()
        highlight.selection = GamutSelection(hue: 30)
        let image = try XCTUnwrap(GamutSelectionMask.make(maps, selection: GamutSelection(hue: 0)).image)
        highlight.mask = GamutHighlight.Mask(photo: URL(fileURLWithPath: "/tmp/a.jpg"), image: image, share: 0.5, summary: "x")
        highlight.clear()
        XCTAssertNil(highlight.selection)
        XCTAssertNil(highlight.mask)
    }

    /// The photo is dark in the main window only while the Statistics window can be seen at its Gamut view.
    @MainActor
    func testThePreviewIsDimmedOnlyWhileTheGamutViewIsInSight() throws {
        let highlight = GamutHighlight(), photo = URL(fileURLWithPath: "/tmp/a.jpg")
        let image = try XCTUnwrap(GamutSelectionMask.make(maps, selection: GamutSelection(hue: 0)).image)
        highlight.mask = GamutHighlight.Mask(photo: photo, image: image, share: 0.5, summary: "x")
        XCTAssertNil(highlight.previewMask(for: photo))
        highlight.isExplained = true
        XCTAssertNotNil(highlight.previewMask(for: photo))
        XCTAssertNil(highlight.previewMask(for: URL(fileURLWithPath: "/tmp/b.jpg")))
        XCTAssertNil(highlight.previewMask(for: nil))
    }

    @MainActor
    func testAWindowTellsWhenItCloses() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 80, height: 60), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var told: [[Bool]] = []
        window.contentView?.addSubview(WindowVisibility.Probe { visible, closing in told.append([visible, closing]) })
        window.close()
        XCTAssertTrue(told.contains([false, true]), "\(told)")
    }

    /// The uncorrected prediction is the printer model of the photo's own sRGB numbers: further from
    /// the intended colours than the corrected one, as the statistics say.
    func testTheAnalysisPredictsThePrintWithoutTheCorrection() throws {
        let profile = try realProfile()
        let photo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Packaging/TestPhotos")
        let file = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: photo, includingPropertiesForKeys: nil)
            .filter { ["jpg", "jpeg", "png", "tif", "tiff"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }.first)
        let maps = try PreviewSession().quickAnalysis(sourceURL: file, printerICC: profile, intent: .perceptual,
                                                      blackPointCompensation: false).maps
        XCTAssertEqual(maps.uncorrectedLab.count, maps.intendedLab.count)
        func distance(_ x: Lab3, _ y: Lab3) -> Double {
            Double(((x.l - y.l) * (x.l - y.l) + (x.a - y.a) * (x.a - y.a) + (x.b - y.b) * (x.b - y.b)).squareRoot())
        }
        var withCorrection = 0.0, without = 0.0
        for i in 0..<maps.count {
            withCorrection += distance(maps.intended(at: i), maps.predicted(at: i))
            without += distance(maps.intended(at: i), try XCTUnwrap(maps.uncorrected(at: i)))
        }
        XCTAssertGreaterThan(without, withCorrection * 1.3, "the correction brings the print closer to the photo")
    }
}
