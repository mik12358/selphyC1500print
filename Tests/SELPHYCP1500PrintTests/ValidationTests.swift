import AppKit
import CoreGraphics
import ImageIO
import SELPHYColorCore
import UniformTypeIdentifiers
import XCTest
@testable import SELPHYCP1500Print

/// The print validation assistant (M3.3): reference data, chart, scan analysis, report, plan.
final class ValidationTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-validation-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Reference values

    func testBuiltInReferencesMatchTheRepositoryData() throws {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("validation/references/colour_targets.json"))) as! [String: Any]
        let sets = json["sets"] as! [[String: Any]]
        XCTAssertEqual(sets.count, ReferenceSet.builtIn.count)
        for (entry, set) in zip(sets, ReferenceSet.builtIn) {
            XCTAssertEqual(entry["id"] as? String, set.id)
            let patches = entry["patches"] as! [[String: Any]]
            XCTAssertEqual(patches.count, set.model.patchCount)
            for (p, q) in zip(patches, set.patches) {
                XCTAssertEqual(p["name"] as? String, q.name)
                XCTAssertEqual(p["lab"] as! [Double], q.lab)
            }
        }
        XCTAssertEqual(ReferenceSet.default.id, "classic-before-2014", "the owner's chart is from before 2014")
        XCTAssertEqual(ReferenceSet.default.patches[0].l, 37.986)
        XCTAssertEqual(Set(ReferenceSet.builtIn.map(\.model)), [.classic24, .sg140])
        XCTAssertEqual(ReferenceSet.builtIn.filter { $0.model == .classic24 }.count, 5)
    }

    func testImportOfCSVAndCGATS() throws {
        let classic = ReferenceSet.default.patches
        let csv = "patch;name;L;a;b\n" + classic.enumerated().map { "\($0.offset + 1);\($0.element.name);\($0.element.l);\($0.element.a);\($0.element.b)" }.joined(separator: "\n")
        let fromCSV = try ReferenceImport.parse(csv, name: "mine.csv")
        XCTAssertEqual(fromCSV.model, .classic24)
        XCTAssertEqual(fromCSV.patches.map(\.lab), classic.map(\.lab))
        XCTAssertTrue(fromCSV.isImported)

        var cgats = "CGATS.17\nORIGINATOR \"test\"\nNUMBER_OF_FIELDS 4\nBEGIN_DATA_FORMAT\nSAMPLE_ID LAB_L LAB_A LAB_B\nEND_DATA_FORMAT\nNUMBER_OF_SETS 24\nBEGIN_DATA\n"
        cgats += classic.enumerated().map { "\($0.offset + 1) \($0.element.l) \($0.element.a) \($0.element.b)" }.joined(separator: "\n")
        cgats += "\nEND_DATA\n"
        XCTAssertEqual(try ReferenceImport.parse(cgats, name: "mine.cgats").patches.map(\.lab), classic.map(\.lab))

        // XYZ data (white Y = 100) are converted to Lab D50.
        var xyz = "BEGIN_DATA_FORMAT\nSAMPLE_NAME XYZ_X XYZ_Y XYZ_Z\nEND_DATA_FORMAT\nBEGIN_DATA\n"
        xyz += classic.map { p in
            let v = LabMath.labToXYZ(p.lab)
            return "\"\(p.name)\" \(v[0] * 100) \(v[1] * 100) \(v[2] * 100)"
        }.joined(separator: "\n") + "\nEND_DATA\n"
        let fromXYZ = try ReferenceImport.parse(xyz, name: "xyz.txt")
        for (p, q) in zip(fromXYZ.patches, classic) {
            XCTAssertEqual(p.l, q.l, accuracy: 1e-6)
            XCTAssertEqual(p.a, q.a, accuracy: 1e-6)
            XCTAssertEqual(p.b, q.b, accuracy: 1e-6)
        }

        XCTAssertThrowsError(try ReferenceImport.parse("L,a,b\n1,2,3\n", name: "short.csv")) {
            XCTAssertEqual($0 as? ReferenceImport.ImportError, .wrongCount(1))
        }
        XCTAssertThrowsError(try ReferenceImport.parse("x,y\n1,2\n", name: "bad.csv")) {
            XCTAssertEqual($0 as? ReferenceImport.ImportError, .missingColumns)
        }
        XCTAssertThrowsError(try ReferenceImport.parse("L,a,b\n1,x,3\n", name: "bad.csv")) {
            XCTAssertEqual($0 as? ReferenceImport.ImportError, .badValue(2))
        }
    }

    // MARK: Chart

    func testChartMatchesTheCommittedManifestAndImage() throws {
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("validation/charts/selphy_chart_v1.json"))) as! [String: Any]
        let chart = ValidationChart.standard
        XCTAssertEqual(manifest["width"] as? Int, chart.width)
        XCTAssertEqual(manifest["height"] as? Int, chart.height)
        let patches = manifest["patches"] as! [[String: Any]]
        XCTAssertEqual(patches.count, chart.patches.count)
        for (p, q) in zip(patches, chart.patches) {
            XCTAssertEqual(p["id"] as? String, q.id)
            XCTAssertEqual(p["group"] as? String, q.group)
            XCTAssertEqual(p["name"] as? String, q.name)
            XCTAssertEqual(p["srgb"] as? [Int], q.srgb)
            XCTAssertEqual(p["rect"] as? [Int], q.rect, q.id)
            for (a, b) in zip(p["lab_intended"] as! [Double], q.labIntended) { XCTAssertEqual(a, b, accuracy: 1.1e-4, q.id) }
        }
        let fiducials = manifest["fiducials"] as! [[String: Any]]
        XCTAssertEqual(fiducials.map { $0["centre"] as! [Double] }, chart.fiducials.map(\.centre))
        XCTAssertEqual((manifest["white_samples"] as! [[String: Any]]).map { $0["rect"] as! [Int] }, chart.whiteSamples.map(\.rect))

        // Pixel for pixel the same as the PNG made by validation/make_chart.py.
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(root.appendingPathComponent("validation/charts/selphy_chart_v1.png") as CFURL, nil))
        let committed = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var decoded = [UInt8](repeating: 0, count: chart.width * chart.height * 4)
        // Decoded in the file's own colour space: no conversion, the stored numbers.
        let context = try XCTUnwrap(CGContext(data: &decoded, width: chart.width, height: chart.height, bitsPerComponent: 8,
                                              bytesPerRow: chart.width * 4, space: committed.colorSpace ?? sRGB,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(committed, in: CGRect(x: 0, y: 0, width: chart.width, height: chart.height))
        let mine = chart.pixels()
        var differing = 0
        for i in stride(from: 0, to: mine.count, by: 4) where mine[i] != decoded[i] || mine[i + 1] != decoded[i + 1] || mine[i + 2] != decoded[i + 2] {
            differing += 1
        }
        XCTAssertEqual(differing, 0, "pixels differing from the committed chart")

        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = folder.appendingPathComponent("chart.png")
        try chart.writePNG(to: png)
        let written = try XCTUnwrap(CGImageSourceCreateWithURL(png as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(written, 0, nil) as! [CFString: Any]
        XCTAssertEqual(properties[kCGImagePropertyDPIWidth] as! Double, 300, accuracy: 0.1)
        XCTAssertEqual(chart.aspect, hypot(1073 - 122, 108 - 122) / hypot(108 - 122, 1640 - 122.0), accuracy: 1e-12)
    }

    // MARK: Scan analysis

    /// The chart as a "scan": scaled up 2x (nearest), turned by quarter turns, on a light lid,
    /// written as a TIFF tagged sRGB (the "scanner profile").
    private func syntheticScan(quarterTurns: Int, to url: URL) throws {
        let chart = ValidationChart.standard
        let pixels = chart.pixels()
        let scale = 2, border = 60
        let w = chart.width * scale, h = chart.height * scale
        let turned = quarterTurns % 2 == 1
        let outW = (turned ? h : w) + 2 * border, outH = (turned ? w : h) + 2 * border
        var out = [UInt8](repeating: 236, count: outW * outH * 4)
        for y in 0..<h {
            for x in 0..<w {
                let s = ((y / scale) * chart.width + x / scale) * 4
                var (tx, ty) = (x, y)
                switch quarterTurns % 4 {
                case 1: (tx, ty) = (h - 1 - y, x)
                case 2: (tx, ty) = (w - 1 - x, h - 1 - y)
                case 3: (tx, ty) = (y, w - 1 - x)
                default: break
                }
                let o = ((ty + border) * outW + tx + border) * 4
                out[o] = pixels[s]; out[o + 1] = pixels[s + 1]; out[o + 2] = pixels[s + 2]
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(out) as CFData))
        let image = try XCTUnwrap(CGImage(width: outW, height: outH, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: outW * 4, space: sRGB,
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                                          decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    func testAnalysisRecoversTheChartThroughScaleAndRotation() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for turns in [0, 1, 2] {
            let url = folder.appendingPathComponent("P0\(turns + 1).tif")
            try syntheticScan(quarterTurns: turns, to: url)
            let scan = try ScanImage.load(url)
            XCTAssertNotNil(scan.embeddedICC, "the TIFF carries its profile")
            let result = try ChartScanAnalysis.analyse(scan, scannerICC: nil, label: "V1", scanName: url.lastPathComponent)
            XCTAssertEqual(result.patches.count, ValidationChart.standard.patches.count)
            XCTAssertLessThan(result.summary.all.mean, 0.05, "turns \(turns)")
            XCTAssertLessThan(result.summary.all.max, 0.3, "turns \(turns)")
            XCTAssertEqual(result.paperWhiteLab[0], 100, accuracy: 0.05)
            XCTAssertEqual(result.summary.darkStepsTotal, 10)
            XCTAssertLessThan(try XCTUnwrap(result.summary.uniformityMax), 0.05)
            XCTAssertEqual(result.marks.count, 4)
            // Scaled 2x from a chart of 300 dpi (1181 px over 100 mm): a 600 dpi scan.
            XCTAssertEqual(try XCTUnwrap(result.scanResolution), 600, accuracy: 3, "turns \(turns)")
            XCTAssertFalse(result.resolutionTooLow)
            let overlay = try XCTUnwrap(ChartScanAnalysis.alignmentImage(scan, result: result))
            XCTAssertEqual(Double(overlay.width) / Double(overlay.height), Double(scan.width) / Double(scan.height), accuracy: 0.01)
            let json = try JSONSerialization.jsonObject(with: ValidationReport.pythonJSON(result)) as! [String: Any]
            XCTAssertEqual(json["label"] as? String, "V1")
            XCTAssertNotNil((json["summary"] as! [String: Any])["colorchecker"])
            XCTAssertTrue(ValidationReport.csv(result).hasPrefix("id,group,name,R,G,B"))
        }
        // A scan without the chart fails with the core's message.
        let blank = folder.appendingPathComponent("blank.tif")
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(blank as CFURL, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertThrowsError(try ChartScanAnalysis.analyse(try ScanImage.load(blank), scannerICC: nil, label: "V0", scanName: "blank")) {
            XCTAssertEqual(($0 as? ScanAnalysisError)?.errorDescription,
                           ScanAnalysisError.core(SELPHY_ERR_CHART_MARKS).errorDescription)
        }
    }

    // MARK: Sheet code

    /// The bytes of the colour channels of every pixel, as decoded from the file (no conversion);
    /// with `skippingCode` the pixels of the sheet-code rectangle are left out.
    static func colourBytes(_ url: URL, skippingCode: Bool = false, onlyCode: Bool = false) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        let bytesPerPixel = image.bitsPerPixel / 8, colourBytes = image.bitsPerComponent / 8 * 3
        let sx = Double(image.width) / Double(ValidationChart.designWidth), sy = Double(image.height) / Double(ValidationChart.designHeight)
        let r = ValidationChart.codeRect.map(Double.init)
        let x0 = Int(r[0] * sx), x1 = Int(((r[0] + r[2]) * sx).rounded(.up)), y0 = Int(r[1] * sy), y1 = Int(((r[1] + r[3]) * sy).rounded(.up))
        var out: [UInt8] = []
        for y in 0..<image.height {
            for x in 0..<image.width {
                let inCode = x >= x0 && x < x1 && y >= y0 && y < y1
                if (skippingCode && inCode) || (onlyCode && !inCode) { continue }
                let o = y * image.bytesPerRow + x * bytesPerPixel
                out.append(contentsOf: data[o..<(o + colourBytes)])
            }
        }
        return out
    }

    func testSheetCodeIsWrittenOnlyInTheMarginAndIsNotAMark() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chart = folder.appendingPathComponent("chart.png"), labelled = folder.appendingPathComponent("P10.png")
        try ValidationChart.standard.writePNG(to: chart)
        try ValidationChart.writeWithCode(chart, code: "P10", to: labelled)
        XCTAssertEqual(try Self.colourBytes(chart, skippingCode: true), try Self.colourBytes(labelled, skippingCode: true),
                       "nothing outside the code rectangle changes")
        let code = try Self.colourBytes(labelled, onlyCode: true)
        XCTAssertLessThan(try XCTUnwrap(code.min()), 200, "the code is written")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(code.min()), UInt8(ValidationChart.codeGrey - 2), "mid-grey on white, never darker")
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(labelled as CFURL, nil)), 0, nil)
                                       as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyDPIWidth] as? Double ?? 0, 300, accuracy: 0.1)
        // The labelled chart, read as a scan, still gives its four marks and its own colours.
        let result = try ChartScanAnalysis.analyse(try ScanImage.load(labelled), scannerICC: nil, label: "V0", scanName: "P10.png")
        for (mark, fiducial) in zip(result.marks, ValidationChart.standard.fiducials) {
            XCTAssertEqual(mark[0], fiducial.centre[0], accuracy: 1.5)
            XCTAssertEqual(mark[1], fiducial.centre[1], accuracy: 1.5)
        }
        XCTAssertLessThan(result.summary.all.mean, 0.05)

        // A 16-bit file (as the corrected copies) keeps every value outside the code.
        let w = ValidationChart.designWidth, h = ValidationChart.designHeight
        var words = [UInt16](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            words[i * 4] = UInt16(truncatingIfNeeded: i &* 2_654_435_761 >> 7)
            words[i * 4 + 1] = UInt16(truncatingIfNeeded: i &* 40_503)
            words[i * 4 + 2] = UInt16(truncatingIfNeeded: (i % w) * 37 + (i / w) * 11)
        }
        let provider = try XCTUnwrap(CGDataProvider(data: words.withUnsafeBytes { Data($0) } as CFData))
        let image = try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: w * 8, space: sRGB,
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let deep = folder.appendingPathComponent("deep.png"), deepLabelled = folder.appendingPathComponent("P01.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(deep as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        try ValidationChart.writeWithCode(deep, code: "P01", to: deepLabelled)
        let deepImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(deepLabelled as CFURL, nil)), 0, nil))
        XCTAssertEqual(deepImage.bitsPerComponent, 16)
        XCTAssertEqual(try Self.colourBytes(deep, skippingCode: true), try Self.colourBytes(deepLabelled, skippingCode: true))
    }

    func testResolutionIsMeasuredFromTheMarks() {
        let centres = ValidationChart.standard.fiducials.map(\.centre)
        XCTAssertEqual(ChartScanAnalysis.resolution(marks: centres) ?? 0, 300, accuracy: 0.1)
        // Half size and turned a quarter: 150 dpi, the minimum.
        let half = centres.map { [1000 - $0[1] / 2, 50 + $0[0] / 2] }
        XCTAssertEqual(ChartScanAnalysis.resolution(marks: half) ?? 0, 150, accuracy: 0.1)
        XCTAssertNil(ChartScanAnalysis.resolution(marks: []))
    }

    func testStatisticsFollowNumpy() {
        XCTAssertEqual(DeltaStats.percentile([1, 2, 3, 4], 50), 2.5)
        XCTAssertEqual(DeltaStats.percentile([1, 2, 3, 4], 95), 3.85, accuracy: 1e-12)
        XCTAssertEqual(DeltaStats.percentile([5], 95), 5)
        let s = DeltaStats([0.1234, 1.98765, 3])
        XCTAssertEqual(s.mean, 1.704)
        XCTAssertEqual(s.median, 1.988)
        XCTAssertEqual(s.n, 3)
    }

    func testScannerCheckOnASyntheticColorChecker() throws {
        // 6 x 4 patches of known sRGB colours; their own Lab is the "reference".
        let columns = 6, rows = 4, pitch = 80, patch = 60
        let w = columns * pitch + 40, h = rows * pitch + 40
        var pixels = [UInt8](repeating: 30, count: w * h * 4)
        var colours: [[Int]] = []
        for r in 0..<rows {
            for c in 0..<columns {
                let rgb = [(r * 60 + c * 30) % 256, (c * 45 + 20) % 256, (r * 70 + 40) % 256]
                colours.append(rgb)
                for y in 0..<patch { for x in 0..<patch {
                    let o = ((20 + r * pitch + (pitch - patch) / 2 + y) * w + 20 + c * pitch + (pitch - patch) / 2 + x) * 4
                    pixels[o] = UInt8(rgb[0]); pixels[o + 1] = UInt8(rgb[1]); pixels[o + 2] = UInt8(rgb[2])
                } }
            }
        }
        let rgb16 = (0..<(w * h)).flatMap { i in (0..<3).map { UInt16(pixels[i * 4 + $0]) * 257 } }
        let scan = ScanImage(width: w, height: h, rgb16: rgb16, embeddedICC: nil, profileName: nil)
        let labs = try ChartScanAnalysis.lab(colours.flatMap { $0.map { UInt16($0) * 257 } }, icc: nil)
        let reference = ReferenceSet(id: "test", model: .classic24, edition: "test", note: "", source: "",
                                     patches: labs.map { ReferencePatch(name: "p", l: $0[0], a: $0[1], b: $0[2]) })
        func centre(_ r: Int, _ c: Int) -> CGPoint { CGPoint(x: 20 + c * pitch + pitch / 2, y: 20 + r * pitch + pitch / 2) }
        let corners = [centre(0, 0), centre(0, 5), centre(3, 0), centre(3, 5)]
        let result = try ScannerCheck.check(scan, corners: corners, reference: reference, scannerICC: nil)
        XCTAssertLessThan(result.summary.max, 0.01)
        XCTAssertTrue(result.isTrustworthy)
        XCTAssertEqual(result.resolution, 1)
        XCTAssertEqual(result.readAsSRGB, true, "no scanner profile and nothing embedded")
        XCTAssertEqual(result.scanInfo?.bitsPerComponent, 16)
        XCTAssertNil(result.scanInfo?.profileDigest)
        // The first patch has a red channel at 0: clipped.
        XCTAssertEqual(result.clippedPatches?.first, 0)
        XCTAssertFalse(result.clippedPatches?.contains(7) ?? true)
        let interpolated = ScannerCheck.patchCentres(corners: corners, model: .classic24)[7]
        XCTAssertEqual(interpolated.x, centre(1, 1).x, accuracy: 1e-9)
        XCTAssertEqual(interpolated.y, centre(1, 1).y, accuracy: 1e-9)
        XCTAssertThrowsError(try ScannerCheck.check(scan, corners: [CGPoint(x: 1, y: 1)] + corners.dropFirst(), reference: reference, scannerICC: nil))
    }

    /// The reference values of the SG go down the columns (A1 to A10, then B1).
    func testThePatchesOfAnSGAreReadInTheOrderOfItsReferenceValues() throws {
        let reference = try XCTUnwrap(ReferenceSet.builtIn(id: "sg-before-2014"))
        for (index, patch) in reference.patches.enumerated() {
            let place = ColourTargetModel.sg140.place(of: index)
            XCTAssertEqual(patch.name, "\(Character(UnicodeScalar(UInt8(65 + place.column))))\(place.row + 1)")
        }
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 130, y: 0), CGPoint(x: 0, y: 90), CGPoint(x: 130, y: 90)]
        let centres = ScannerCheck.patchCentres(corners: corners, model: .sg140)
        XCTAssertEqual(centres[1].y, 10, accuracy: 1e-9, "A2 is below A1")
        XCTAssertEqual(centres[10].x, 10, accuracy: 1e-9, "B1 is beside A1")
        XCTAssertEqual(centres[139], CGPoint(x: 130, y: 90))
    }

    /// A result kept by 2.0.4 or earlier: the SG's patches along the rows against values down the columns.
    func testAnOldResultOfAnSGIsPutInOrder() throws {
        let reference = try XCTUnwrap(ReferenceSet.builtIn(id: "sg-before-2014")), model = ColourTargetModel.sg140
        let labs = reference.patches.map(\.lab)
        func result(_ measured: [[Double]], clipped: [Int]) -> ScannerCheckResult {
            let de = zip(measured, labs).map { LabMath.deltaE00($0, $1) }
            return ScannerCheckResult(referenceID: reference.id, referenceTitle: reference.title, corners: [], measuredLab: measured, referenceLab: labs,
                                      de00: de, summary: DeltaStats(de), profileUsed: "p", alternativeProfile: "e", alternativeMean: 30, clippedPatches: clipped)
        }
        var alongRows = labs
        for index in labs.indices { let place = model.place(of: index); alongRows[place.row * model.columns + place.column] = labs[index] }
        var session = ValidationSessionData()
        session.scannerCheck = result(alongRows, clipped: [1])       // second along the top row: B1
        session.againCheck = result(labs, clipped: [10])
        let read = try JSONDecoder().decode(ValidationSessionData.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(read.scannerCheck?.measuredLab, labs)
        XCTAssertEqual(read.scannerCheck?.clippedPatches, [10])
        XCTAssertNil(read.scannerCheck?.alternativeMean)
        XCTAssertEqual(read.againCheck, session.againCheck, "already in order: left as it is")
        XCTAssertEqual(try XCTUnwrap(read.recheckComparison).difference.mean, 0, accuracy: 0.001)
    }

    // MARK: Report

    private func result(_ label: String, mean: Double, p95: Double, neutral: Double = 2, uniformity: Double = 0.4, de: Double) -> ChartScanResult {
        let patches = (0..<20).map { MeasuredPatch(id: "p\($0)", group: "colorchecker", name: "p", srgb: [0, 0, 0], intendedLab: [50, 0, 0], measuredLab: [50, 0, 0], de00: de) }
        var summary = ScanSummary.make(patches)
        summary.all = DeltaStats(mean: mean, median: mean, p95: p95, max: p95 + 1, n: 20)
        summary.neutralChromaP95 = neutral
        summary.uniformityMax = uniformity
        return ChartScanResult(label: label, scan: "\(label).tif", paperWhiteLab: [95, 0, 2], patches: patches, summary: summary, marks: [])
    }

    func testGatesAndMarkdown() {
        let results: [ChartVariant: ChartScanResult] = [
            .v0: result("V0", mean: 8.9, p95: 15, de: 9), .v1: result("V1", mean: 4.9, p95: 9, de: 5),
            .v2: result("V2", mean: 3.0, p95: 7, de: 3), .v3: result("V3", mean: 7.2, p95: 12, uniformity: 1.3, de: 7),
        ]
        let gates = ValidationReport.gates(results)
        func gate(_ prefix: String) -> ValidationReport.Gate? { gates.first { $0.name.hasPrefix(prefix) } }
        XCTAssertEqual(gate("G1 ")?.passed, true)
        XCTAssertEqual(gate("G1b")?.passed, true)
        XCTAssertEqual(gate("G1b")?.detail, "20 improved, 0 worsened of 20")
        XCTAssertEqual(gate("G2")?.passed, true)
        XCTAssertEqual(gate("G3")?.passed, true, "V3 worse than V1 by more than 1 dE00")
        XCTAssertEqual(gate("G4 sheet uniformity V3")?.passed, false)
        let text = ValidationReport.markdown(results: results, models: [:], scannerCheck: nil,
                                             visual: [VisualVerdict(photoRole: "portrait", choice: .corrected, notes: "skin better")],
                                             record: "Date: today")
        XCTAssertTrue(text.contains("| V1 | corrected, Perceptual, Image Optimize OFF (main result) | 4.90 |"))
        XCTAssertTrue(text.contains("Lower mean dE00: **V2 (Relative colorimetric)**"))
        XCTAssertTrue(text.contains("| portrait | corrected (V1) | skin better |"))
        XCTAssertTrue(text.contains("Scanner chain not checked"))
        XCTAssertTrue(text.contains("## Session record"))
    }

    /// A session like the owner's first one: the scanner floor at L* 20, the correction clearly
    /// better on both pairs, the intents equal, Image Optimize slightly worse.
    private func findingsSession() -> [ChartVariant: ChartScanResult] {
        let chart = ValidationChart.standard
        func sheet(_ variant: ChartVariant, de: Double) -> ChartScanResult {
            let patches = chart.patches.enumerated().map { index, p -> MeasuredPatch in
                let floorL = max(p.labIntended[0], 20)
                // A few patches go the other way, as on real sheets.
                let wobble = index % 9 == 0 ? 1.5 : 0
                return MeasuredPatch(id: p.id, group: p.group, name: p.name, srgb: p.srgb, intendedLab: p.labIntended,
                                     measuredLab: [floorL, p.labIntended[1] + 4, p.labIntended[2] + 5],
                                     de00: p.labIntended[0] < 20 ? 12 : de + (variant == .v1 || variant == .v3 ? wobble : 0))
            }
            return ChartScanResult(label: variant.rawValue, scan: "\(variant.rawValue).tif", paperWhiteLab: [95, 0, 2], patches: patches,
                                   summary: .make(patches), marks: [])
        }
        return [.v0: sheet(.v0, de: 7), .v1: sheet(.v1, de: 5), .v2: sheet(.v2, de: 5.1), .v3: sheet(.v3, de: 5.8), .v4: sheet(.v4, de: 7.8)]
    }

    func testFindingsGiveTheSettingsForTheMostFaithfulPrints() throws {
        let results = findingsSession()
        let model = results[.v0]!.patches.map { p -> MeasuredPatch in
            var predicted = p
            predicted.measuredLab = p.intendedLab
            return predicted
        }
        let findings = ValidationFindings.make(results: results, models: [.v0: model, .v1: model, .v2: model],
                                               visual: [VisualVerdict(photoRole: "market", choice: .corrected, notes: "")])
        XCTAssertEqual(try XCTUnwrap(findings.scannerFloor), 20, accuracy: 0.01)
        XCTAssertEqual(findings.measurableFrom, 24, accuracy: 0.01)
        XCTAssertFalse(findings.isMeasurable(results[.v0]!.patches.first { $0.id == "dark-01" }!))
        let main = try XCTUnwrap(findings.pair(.v0, .v1))
        XCTAssertEqual(main.verdict, .better)
        XCTAssertEqual(try XCTUnwrap(findings.pair(.v4, .v3)).verdict, .better)
        XCTAssertEqual(try XCTUnwrap(findings.pair(.v1, .v2)).verdict, .same)
        XCTAssertEqual(try XCTUnwrap(findings.pair(.v1, .v3)).verdict, .worse)
        XCTAssertEqual(try XCTUnwrap(findings.pair(.v0, .v4)).verdict, .worse)
        XCTAssertEqual(findings.modelOffsets.count, 5)
        XCTAssertEqual(findings.modelOffsets[0].db, 5, accuracy: 0.01)

        let advice = findings.advice(.report).map(\.text)
        XCTAssertTrue(advice[0].hasPrefix("Pre-correct the photos"), advice[0])
        XCTAssertTrue(advice[0].contains("The second pair of sheets confirms it"))
        XCTAssertTrue(advice.contains { $0.hasPrefix("Rendering intent: Perceptual and Relative colorimetric measure the same") })
        XCTAssertTrue(advice.contains { $0.hasPrefix("Printer Image Optimize: keep it OFF") })
        XCTAssertTrue(advice.contains { $0.hasPrefix("Photographs judged by eye: the corrected copy closer to the screen in 1 of 1") })
        let limits = findings.limits(.report).map(\.text)
        XCTAssertTrue(limits.contains { $0.hasPrefix("Shadows: this scanner reads the darkest patches as about L* 20") })
        XCTAssertTrue(limits.contains { $0.hasPrefix("Every sheet differs from the profile's own prediction") })

        let report = ValidationReport.markdown(results: results, models: [:], scannerCheck: nil, visual: [], record: "", findings: findings)
        XCTAssertTrue(report.contains("## Conclusions"))
        XCTAssertTrue(report.contains("## Paired comparisons (same patch on two sheets)"))
        XCTAssertTrue(report.contains("| V0 -> V1 | does the correction help? (main result) |"))
        XCTAssertTrue(report.contains("## Measured against the profile's own prediction"))

        var session = ValidationSessionData()
        session.plan = ValidationPlan.make(mode: .scanner, photos: [], seed: 3)
        for item in session.plan {
            if let variant = item.chartVariant { session.scans[item.code] = ScanEntry(name: "\(item.code).tif", bookmark: Data(), result: results[variant]) }
        }
        session.record = "Prints rested two days."
        let ai = ValidationAIExport.markdown(session: session, models: [.v0: model, .v1: model, .v2: model], findings: findings,
                                             context: .init(appVersion: "0.0.23", date: Date(timeIntervalSince1970: 0), printerProfileName: "CP1500.icc", paper: nil))
        let order = ["## Instructions for the AI reading this file", "**Summary**", "**Detailed report**", "## Context", "## Method",
                     "## Rules for reading the numbers", "## Conclusions computed by the app", "## Summary per variant",
                     "## Patches of V0", "## Patches of V4", "## Photographs judged by eye", "## Session notes written by the user"]
        var position = ai.startIndex
        for heading in order {
            let found = try XCTUnwrap(ai.range(of: heading, range: position..<ai.endIndex), "missing or out of order: \(heading)")
            position = found.upperBound
        }
        // Every patch of every sheet, with its prediction.
        let rows = ai.components(separatedBy: "\n").filter { $0.hasPrefix("| colorchecker-01 |") }
        XCTAssertEqual(rows.count, 5)
        XCTAssertTrue(ai.contains("Prints rested two days."))
        XCTAssertTrue(ai.contains("SHA-256 unknown"))
        XCTAssertFalse(ai.contains(".tif"), "no file names of scans")
    }

    func testModelPredictionAgreesWithTheProcedure() throws {
        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"] else {
            throw XCTSkip("Set SELPHY_TEST_PRINTER_PROFILE to run real-profile tests.")
        }
        let icc = try Data(contentsOf: URL(fileURLWithPath: path))
        // Documentation/PHYSICAL_VALIDATION.md: about 8.9 (V0), 4.9 (V1), 3.0 (V2).
        let v0 = try ValidationReport.modelSummary(printerICC: icc, variant: .v0).all.mean
        let v1 = try ValidationReport.modelSummary(printerICC: icc, variant: .v1).all.mean
        let v2 = try ValidationReport.modelSummary(printerICC: icc, variant: .v2).all.mean
        XCTAssertEqual(v0, 8.9, accuracy: 0.3)
        XCTAssertEqual(v1, 4.9, accuracy: 0.3)
        XCTAssertEqual(v2, 3.0, accuracy: 0.3)
        XCTAssertEqual(try ValidationReport.modelSummary(printerICC: icc, variant: .v3).all.mean, v1)
    }

    // MARK: Plan and session

    func testPlanIsCompleteBlindAndReproducible() {
        let plan = ValidationPlan.make(mode: .scanner, photos: PhotoRole.allCases, seed: 20261128)
        let sheets = ChartVariant.allCases.count + PhotoRole.allCases.count
        XCTAssertEqual(plan.count, sheets, "the chart variants, one sheet per photograph with original and corrected")
        XCTAssertEqual(Set(plan.map(\.code)).count, sheets)
        let pairs = plan.compactMap { item -> (PhotoRole, Bool)? in
            if case .photoPair(let role, let correctedFirst) = item.content { return (role, correctedFirst) } else { return nil }
        }
        XCTAssertEqual(Set(pairs.map(\.0)), Set(PhotoRole.allCases), "every photograph once")
        XCTAssertTrue(pairs.contains { $0.1 } && pairs.contains { !$0.1 }, "the corrected half is drawn at random")
        XCTAssertEqual(plan.first?.code, "P01")
        XCTAssertEqual(plan.filter { $0.imageOptimizeOn }.count, 2, "V3 and V4")
        XCTAssertEqual(Set(plan.compactMap(\.chartVariant)), Set(ChartVariant.allCases))
        XCTAssertEqual(ValidationPlan.make(mode: .scanner, photos: PhotoRole.allCases, seed: 20261128), plan)
        XCTAssertNotEqual(ValidationPlan.make(mode: .scanner, photos: PhotoRole.allCases, seed: 1).map(\.variantLabel), plan.map(\.variantLabel))
        let visual = ValidationPlan.make(mode: .visual, photos: [.market], seed: 3)
        XCTAssertEqual(visual.count, 3)
        XCTAssertTrue(Set(visual.map(\.variantLabel)).isSubset(of: ["V0", "V1", "market/V0-V1", "market/V1-V0"]))
        let key = ValidationPlan.keyCSV(plan)
        XCTAssertTrue(key.hasPrefix("print_order_code,variant,content,printer_image_optimize\n"))
        let order = ValidationPlan.printOrderCSV(plan)
        XCTAssertFalse(order.contains("V1"), "the print order does not reveal the content")
        XCTAssertTrue(ValidationModel.readme(plan: plan).contains(String(format: "P%02d", sheets)))
        XCTAssertTrue(key.contains("top or left half: "), "the key says which half is which")
        XCTAssertTrue(ValidationModel.name(URL(fileURLWithPath: "/x/P05.tif"), matches: "P05"))
        XCTAssertTrue(ValidationModel.name(URL(fileURLWithPath: "/x/p05 scan.tiff"), matches: "P05"))
        XCTAssertFalse(ValidationModel.name(URL(fileURLWithPath: "/x/P050.tif"), matches: "P05"))
        XCTAssertFalse(ValidationModel.name(URL(fileURLWithPath: "/x/P06.tif"), matches: "P05"))
    }

    @MainActor
    func testSessionIsSavedAndRestored() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appendingPathComponent("session.json")
        let suite = "selphy-validation-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let model = ValidationModel(settings: settings, storeURL: store)
        XCTAssertEqual(model.data.reference.id, ReferenceSet.defaultID)
        XCTAssertEqual(model.data.visual.count, PhotoRole.allCases.count)
        model.data.mode = .visual
        model.makePlan()
        model.data.record = "Date: Saturday"
        model.data.referenceID = "classic-after-2014"
        let restored = ValidationModel(settings: settings, storeURL: store)
        XCTAssertEqual(restored.data, model.data)
        XCTAssertEqual(restored.data.reference.edition, "from November 2014")
        restored.reset()
        XCTAssertEqual(ValidationModel(settings: settings, storeURL: store).data.mode, .scanner)
    }

    @MainActor
    func testExportOfThePrintSet() throws {
        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"] else {
            throw XCTSkip("Set SELPHY_TEST_PRINTER_PROFILE to run real-profile tests.")
        }
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = ValidationPlan.make(mode: .scanner, photos: [], seed: 5)
        let target = try ValidationModel.writePrintSet(plan: plan, photos: [], folder: folder, profileURL: URL(fileURLWithPath: path))
        let names = try FileManager.default.contentsOfDirectory(atPath: target.path).sorted()
        XCTAssertEqual(names, ["KEY - open only after scanning", "P01.png", "P02.png", "P03.png", "P04.png", "P05.png", "READ ME.txt", "print-order.csv"])
        // V0 and V4 are the same file, as V1 and V3; V1 and V2 differ from the original.
        func data(_ variant: ChartVariant) throws -> Data {
            let code = plan.first { $0.chartVariant == variant }!.code
            return try Data(contentsOf: target.appendingPathComponent("\(code).png"))
        }
        // Each chart carries its own code in the margin: compared without it.
        func outside(_ variant: ChartVariant) throws -> [UInt8] {
            let code = plan.first { $0.chartVariant == variant }!.code
            return try Self.colourBytes(target.appendingPathComponent("\(code).png"), skippingCode: true)
        }
        XCTAssertEqual(try outside(.v0), try outside(.v4))
        XCTAssertEqual(try outside(.v1), try outside(.v3))
        XCTAssertNotEqual(try outside(.v0), try outside(.v1))
        XCTAssertNotEqual(try outside(.v1), try outside(.v2))
        XCTAssertNotEqual(try data(.v0), try data(.v4), "the codes differ")
        let key = try String(contentsOf: target.appendingPathComponent("KEY - open only after scanning/run-plan.csv"), encoding: .utf8)
        XCTAssertEqual(key, ValidationPlan.keyCSV(plan))
    }
}

final class CGATSTokenTests: XCTestCase {
    func testQuotedNamesStayWhole() {
        XCTAssertEqual(ReferenceImport.cgatsTokens("\"dark skin\" 37.9 13.5\t14.0"), ["dark skin", "37.9", "13.5", "14.0"])
        XCTAssertEqual(ReferenceImport.cgatsTokens("  A1   96.5  "), ["A1", "96.5"])
        XCTAssertEqual(ReferenceImport.cgatsTokens("\"\" 1"), ["", "1"])
    }

    // MARK: Reference values as other programs write them

    private var sg: [ReferencePatch] { ReferenceSet.builtIn(id: "sg-before-2014")!.patches }

    func testARowThatEndsBeforeItsNameIsNumbered() throws {
        var text = "BEGIN_DATA_FORMAT\nLAB_L LAB_A LAB_B SAMPLE_NAME\nEND_DATA_FORMAT\nBEGIN_DATA\n"
        text += (0..<24).map { $0 == 3 ? "50 1 2" : "50 1 2 patch\($0)" }.joined(separator: "\n") + "\nEND_DATA\n"
        let patches = try ReferenceImport.parse(text, name: "short.txt").patches
        XCTAssertEqual(patches[2].name, "patch2")
        XCTAssertEqual(patches[3].name, "4")
        XCTAssertEqual(patches[3].lab, [50, 1, 2])
    }

    func testOnlyRealNumbersAreColours() {
        for bad in ["nan", "inf", "-infinity"] {
            XCTAssertThrowsError(try ReferenceImport.parse("L,a,b\n50,\(bad),3\n", name: "bad.csv")) {
                XCTAssertEqual($0 as? ReferenceImport.ImportError, .badValue(2), bad)
            }
        }
    }

    func testFilesFromSpreadsheetsAreRead() throws {
        let csv = "L;a;b;name\n" + (0..<24).map { "50,5;1;2;café \($0)" }.joined(separator: "\n")
        let files = [Data(csv.utf8), Data([0xEF, 0xBB, 0xBF]) + Data(csv.utf8), try XCTUnwrap(csv.data(using: .utf16)),
                     try XCTUnwrap(csv.data(using: .windowsCP1252))]
        for file in files {
            let patches = try ReferenceImport.parse(ReferenceImport.text(from: file), name: "excel.csv").patches
            XCTAssertEqual(patches.count, 24)
            XCTAssertEqual(patches.first, ReferencePatch(name: "café 0", l: 50.5, a: 1, b: 2))
        }
    }

    /// Values listed along the rows (A1, B1, C1…) go to their places when every patch is named by its place.
    func testAnSGListedAlongTheRowsIsPutInOrder() throws {
        func text(_ patches: [ReferencePatch]) -> String {
            "name,L,a,b\n" + patches.map { "\($0.name),\($0.l),\($0.a),\($0.b)" }.joined(separator: "\n")
        }
        let model = ColourTargetModel.sg140
        let rows = (0..<model.rows).flatMap { row in (0..<model.columns).map { sg[$0 * model.rows + row] } }
        XCTAssertEqual(rows[1].name, "B1")
        XCTAssertEqual(try ReferenceImport.parse(text(rows), name: "rows.csv").patches, sg)
        XCTAssertEqual(try ReferenceImport.parse(text(sg), name: "columns.csv").patches, sg)
        let padded = rows.map { ReferencePatch(name: "\($0.name.first!)" + ($0.name.count == 2 ? "0" : "") + $0.name.dropFirst(), l: $0.l, a: $0.a, b: $0.b) }
        XCTAssertEqual(try ReferenceImport.parse(text(padded), name: "padded.csv").patches.map(\.lab), sg.map(\.lab))
        // Without such names the order of the file is the order of the patches, as the app says.
        let numbered = rows.enumerated().map { ReferencePatch(name: "\($0.offset + 1)", l: $0.element.l, a: $0.element.a, b: $0.element.b) }
        XCTAssertEqual(try ReferenceImport.parse(text(numbered), name: "numbers.csv").patches, numbered)
    }

    // MARK: Faster, with the same numbers

    func testTheMedianOfAPatchIsTheOneOfThePercentile() {
        var generator = SystemRandomNumberGenerator()
        for count in [1, 2, 3, 4, 25, 26, 441] {
            for _ in 0..<20 {
                var values = (0..<count).map { _ in UInt16.random(in: 0...UInt16.max, using: &generator) }
                let expected = UInt16(DeltaStats.percentile(values.map(Double.init), 50))
                XCTAssertEqual(ScannerCheck.median(&values), expected)
            }
        }
    }
}
