import CoreGraphics
import Foundation
import SELPHYColorCore

/// The check of a printed photo with the scanner (owner's request, 2026-12-27): even areas chosen on the
/// sheet as it was printed, with the colour the printer's profile predicts for each, and what a scan of
/// the print measured there. It never changes a photo or a print.
///
/// It is kept with the sheet in the history (PrintRecord.scanCheck). Scanner and prediction both weigh on
/// the absolute differences, more than most prints do; between two scans made in the same way they cancel
/// out, so what it tells best is whether prints change over time.
struct ScanCheck: Codable, Equatable, Sendable {
    /// A square of the sheet, in printer dots of the whole paper, and its colours (L*a*b* D50, relative
    /// to the paper white).
    struct Area: Codable, Equatable, Sendable {
        var x: Int, y: Int, size: Int
        /// What the printer's profile predicts for the dots sent.
        var expected: [Double]
        /// The photo's own colour there; nil when the originals were not at hand.
        var original: [Double]?
        /// The name of the patch, on a printed ColorChecker.
        var name: String?

        /// Tones a flatbed hardly tells apart: shown, but left out of the mean.
        var isDark: Bool { expected[0] < ScanCheck.darkL }
        /// How far the print is expected to be from the photo, when that is more than a trace: colours
        /// out of the SELPHY's reach, or moved by the rendering intent (*Perceptual* moves them all a little).
        var beyondThePrinter: Double? {
            original.map { LabMath.deltaE00($0, expected) }.flatMap { $0 >= ScanCheck.notPrintable ? $0 : nil }
        }
        var rect: [Int] { [x, y, size, size] }
    }

    /// One scan of the print.
    struct Measurement: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var date: Date
        /// The names of the scan and of the scanner profile it was read with.
        var scan: String
        var profile: String
        /// The colour of each area, relative to the paper white, in the order of the areas.
        var printed: [[Double]]
        /// Whether the paper white was measured on the print; if not, it is that of the printer's profile.
        var whiteMeasured: Bool
        /// The scan's resolution on the print, in pixels per inch.
        var resolution: Double
        /// Whether the corners of the print were marked by hand.
        var byHand = false
        /// The settings noted for the scanner's profile when the scan was measured.
        var notes: String?
    }

    var areas: [Area]
    /// Bare paper on the sheet, to measure its white; nil when the photo covers it all.
    var white: Area?
    /// The paper white of the printer's profile (L*a*b* D50), for when there is no bare paper.
    var paperWhite: [Double]
    var measurements: [Measurement] = []
    /// The edition of the ColorChecker (ReferenceSet.id) when the sheet is one, not a photo.
    var chart: String?

    static let darkL = 25.0
    static let notPrintable = 3.0
    /// Squares of 5 mm (3.5 or 2.5 for colours that no larger one shows evenly), 4 mm from the edges of the
    /// paper: large enough for the scanner to be out of the glow of what is around, and up to 16 of them.
    static let size = 59, edge = 48, most = 16
    /// Under `few` areas the check says little; under `least` it is not worth doing.
    static let least = 5, few = 10

    /// For a sheet made for `area` and fitted into another paper: the white the printer had left around it is
    /// not on that paper, so bare paper found there is no longer measured (the profile's white is used).
    mutating func forgetWhite(outside area: PrintRaster.PixelRect) {
        guard let white else { return }
        let border = SheetPaper.border(around: area)
        let isInside = white.x >= border.x && white.y >= border.y
            && white.x + white.size <= border.x + area.width && white.y + white.size <= border.y + area.height
        if !isInside { self.white = nil }
    }

    /// The same areas with the same expected colours: measurements that can be compared.
    func isComparable(with other: ScanCheck) -> Bool {
        areas.map(\.rect) == other.areas.map(\.rect) && areas.map(\.expected) == other.areas.map(\.expected)
    }

    /// The difference of each area from what was expected (dE00).
    func differences(_ measurement: Measurement) -> [Double] {
        zip(areas, measurement.printed).map { LabMath.deltaE00($0.expected, $1) }
    }

    /// The mean difference, dark tones left out (all of them, when there is nothing else).
    func mean(_ values: [Double]) -> Double {
        let light = zip(areas, values).filter { !$0.0.isDark }.map(\.1)
        let used = light.isEmpty ? values : light
        return used.reduce(0, +) / Double(max(1, used.count))
    }

    /// How far a scan is from an earlier one of the same sheet or of a reprint of it.
    struct Change: Equatable {
        var differences: [Double]
        var mean: Double
        var largest: Double
        /// Smaller changes are not worth reading anything into.
        var isNoticeable: Bool { mean >= 1.5 || largest >= 3 }
    }

    func change(from earlier: Measurement, to later: Measurement) -> Change {
        let differences = zip(earlier.printed, later.printed).map { LabMath.deltaE00($0, $1) }
        let light = zip(areas, differences).filter { !$0.0.isDark }.map(\.1)
        return Change(differences: differences, mean: mean(differences), largest: (light.isEmpty ? differences : light).max() ?? 0)
    }
}

/// How the print compares with what was expected, in words.
enum ScanVerdict: Equatable, Sendable {
    case close, withinTheScanner, far

    init(mean: Double) {
        switch mean {
        case ..<3: self = .close
        case ..<6: self = .withinTheScanner
        default: self = .far
        }
    }

    var text: String {
        switch self {
        case .close: tr("The print is close to the expected colours.")
        case .withinTheScanner: tr("Differences of this size may come from the scanner or the profile as much as from the print. If the print looks right to you, it is.")
        case .far: tr("The print is far from the expected colours. Check first that the scanner profile is the right one and that every automatic correction of the scanning software is off; then the ink cassette and Image Optimize on the printer.")
        }
    }

    var kind: MessageKind {
        switch self {
        case .close: .success
        case .withinTheScanner: .info
        case .far: .warning
        }
    }
}

enum ScanCheckAnalysis {
    enum Problem: LocalizedError, Equatable {
        case core(String)
        case notFound
        case notFoundByHand
        case noPrinterProfile

        var errorDescription: String? {
            switch self {
            case .core(let message): trf("Colour core error: %@", message)
            case .notFound: tr("The sheet was not recognised in the scan. If it is the right print, click its four corners on the scan: top left, top right, bottom right and bottom left of the sheet as shown beside it.")
            case .notFoundByHand: tr("The scan does not match this sheet within the corners marked. Check that it is the right print, then mark the corners again.")
            case .noPrinterProfile: tr("Choose the printer ICC profile in Settings first.")
            }
        }
    }

    private static func check(_ status: selphy_status) throws {
        if status != SELPHY_OK { throw Problem.core(String(cString: selphy_status_message(status))) }
    }

    // MARK: The sheet

    /// The check of a sheet just made from the copies on hand. `originals`: the photo before the
    /// correction in each place, for the colours they have there.
    static func prepare(raster: PrintRaster.Bitmap, area: PrintRaster.PixelRect, originals: [URL?], adjustments: [URL: PhotoAdjustments] = [:],
                        layout: SheetLayout, fit: PrintFit, position: CropPosition, decoration: SheetDecoration, printerICC: Data) throws -> ScanCheck {
        let sheet = onPaper(raster, area: area)
        var plain = decoration
        plain.colours = nil
        // Reduced photos are enough for the mean colour of squares of 5 mm; as adjusted, which is what the print is to match.
        let photos = originals.map { $0.flatMap { url in
            url.withSecurityScope { Thumbnail.make(url: $0, maxPixel: 1800, adjustments: adjustments[url] ?? PhotoAdjustments.none) }
        } }
        let paper = BorderlessRaster.postcard.isRaster(raster) ? SheetPaper.borderless.area : area
        let complete = zip(originals, photos).allSatisfy { ($0 == nil) == ($1 == nil) } && photos.contains { $0 != nil }
        guard complete else { return try prepare(sheet, printerICC: printerICC) }
        // The places are those of the sheet printed: decided by the photos themselves, not by the reduced ones.
        let sizes = zip(originals, photos).map { url, photo in
            url.flatMap(ImageInfo.orientedPixelSize(of:)) ?? photo.map { CGSize(width: $0.width, height: $0.height) }
        }
        let original = try PrintImageView.makeRaster(places: photos, layout: layout, fit: fit, position: position, decoration: plain, area: paper, sizes: sizes)
        return try prepare(sheet, original: onPaper(original, area: paper), printerICC: printerICC)
    }

    /// The sheet as it lies on the paper, white border included, from the raster sent and its place.
    static func onPaper(_ raster: PrintRaster.Bitmap, area: PrintRaster.PixelRect) -> PrintRaster.Bitmap {
        if BorderlessRaster.postcard.isRaster(raster) { return BorderlessRaster.postcard.onPaper(raster) }
        let border = SheetPaper.border(around: area)
        if border.x == 0, border.y == 0 { return raster }
        var paper = PrintRaster.Bitmap(white: raster.width + 2 * border.x, raster.height + 2 * border.y)
        paper.paste(raster, x: border.x, y: border.y)
        return paper
    }

    private static func rgb(_ sheet: PrintRaster.Bitmap) -> [UInt8] {
        let count = sheet.width * sheet.height
        return [UInt8](unsafeUninitializedCapacity: count * 3) { out, used in
            sheet.pixels.withUnsafeBufferPointer { source in
                for i in 0..<count {
                    out[i * 3] = source[i * 4]; out[i * 3 + 1] = source[i * 4 + 1]; out[i * 3 + 2] = source[i * 4 + 2]
                }
            }
            used = count * 3
        }
    }

    /// Chooses the areas of a sheet. `original`: the same sheet made of the photos before the
    /// correction, for the colours they have there.
    static func prepare(_ sheet: PrintRaster.Bitmap, original: PrintRaster.Bitmap? = nil, printerICC: Data) throws -> ScanCheck {
        let pixels = rgb(sheet)
        var found = [selphy_check_area](repeating: selphy_check_area(), count: ScanCheck.most)
        var white = selphy_check_area()
        var count: Int32 = 0
        try check(printerICC.withUnsafeBytes {
            selphy_check_choose_areas($0.bindMemory(to: UInt8.self).baseAddress, printerICC.count, pixels, sheet.width, sheet.height,
                                      Int32(ScanCheck.size), Int32(ScanCheck.edge), Int32(ScanCheck.most), 30, 12, &found, &count, &white)
        })
        func area(_ a: selphy_check_area) -> ScanCheck.Area {
            ScanCheck.Area(x: Int(a.x), y: Int(a.y), size: Int(a.size), expected: [a.lab.0, a.lab.1, a.lab.2].map(DeltaStats.round3))
        }
        // From the top of the sheet down, as they are numbered.
        var areas = found.prefix(Int(count)).map(area).sorted { ($0.y / ScanCheck.size, $0.x) < ($1.y / ScanCheck.size, $1.x) }
        if let original, original.width == sheet.width, original.height == sheet.height, !areas.isEmpty {
            let colours = try ChartScanAnalysis.lab(areas.flatMap { mean(of: original, in: $0) }, icc: nil)
            for index in areas.indices { areas[index].original = colours[index].map(DeltaStats.round3) }
        }
        return ScanCheck(areas: areas, white: white.size > 0 ? area(white) : nil, paperWhite: paperWhite(of: printerICC))
    }

    /// The mean of the inner 60% of an area, the part the expected colour is that of (selphy_check_choose_areas).
    static func mean(of sheet: PrintRaster.Bitmap, in area: ScanCheck.Area) -> [UInt16] {
        var sums = [0, 0, 0]
        let side = Int(Double(area.size) * 0.6 + 0.5), left = area.x + (area.size - side) / 2, top = area.y + (area.size - side) / 2
        for y in top..<top + side {
            for x in left..<left + side {
                for c in 0..<3 { sums[c] += Int(sheet.pixels[(y * sheet.width + x) * 4 + c]) }
            }
        }
        return sums.map { UInt16(($0 * 257 + side * side / 2) / (side * side)) }
    }

    /// The media white of a printer profile (its `wtpt` tag), in L*a*b* D50; pure white without one.
    static func paperWhite(of icc: Data) -> [Double] {
        let bytes = [UInt8](icc)
        func number(_ at: Int) -> Int { (0..<4).reduce(0) { $0 << 8 | Int(bytes[at + $1]) } }
        guard bytes.count > 132 else { return [100, 0, 0] }
        let count = number(128)
        guard count < 200, bytes.count >= 132 + count * 12 else { return [100, 0, 0] }
        for index in 0..<count where number(132 + index * 12) == 0x77747074 {   // 'wtpt'
            let offset = number(132 + index * 12 + 4)
            guard offset + 20 <= bytes.count else { break }
            let xyz = (0..<3).map { Double(Int32(truncatingIfNeeded: number(offset + 8 + $0 * 4))) / 65536 }
            guard xyz.allSatisfy({ $0 > 0.2 && $0 < 1.2 }) else { break }
            return LabMath.xyzToLab(xyz).map(DeltaStats.round3)
        }
        return [100, 0, 0]
    }

    // MARK: The scan

    /// Where the sheet lies in the scan: from its dots to scan pixels.
    struct Alignment: Sendable {
        var matrix: [Double]
        var match: Double
    }

    /// Finds the sheet in the scan. `corners`: marked by hand in scan pixels (top left, top right, bottom
    /// right, bottom left of the sheet).
    static func align(_ sheet: PrintRaster.Bitmap, in scan: ScanImage, corners: [CGPoint]? = nil) throws -> Alignment {
        let pixels = rgb(sheet)
        var matrix = [Double](repeating: 0, count: 9)
        var match = 0.0
        let marked = corners?.map { selphy_point(x: $0.x, y: $0.y) }
        func run(_ initial: UnsafePointer<selphy_point>?) -> selphy_status {
            scan.rgb16.withUnsafeBufferPointer {
                selphy_check_align(pixels, sheet.width, sheet.height, $0.baseAddress, scan.width, scan.height, initial, &matrix, &match)
            }
        }
        if let marked, marked.count == 4 {
            // Corners in the wrong order make a mirrored sheet, which the core refuses.
            let status = marked.withUnsafeBufferPointer { run($0.baseAddress) }
            if status == SELPHY_ERR_ARGUMENT || status == SELPHY_OK && match < 0.8 { throw Problem.notFoundByHand }
            try check(status)
        } else {
            try check(run(nil))
            if match < SELPHY_CHECK_MATCH { throw Problem.notFound }
        }
        return Alignment(matrix: matrix, match: match)
    }

    /// Reads the areas in the scan. The scanner profile, or else the one in the scan, is needed.
    static func measure(_ check: ScanCheck, in scan: ScanImage, at alignment: Alignment, scannerICC: Data?, profileName: String,
                        scanName: String, byHand: Bool, notes: String? = nil, date: Date = Date()) throws -> ScanCheck.Measurement {
        guard let icc = scannerICC ?? scan.embeddedICC else { throw ScanAnalysisError.noScannerProfile }
        let samples = try ChartScanAnalysis.sample(scan, homography: alignment.matrix, rects: check.areas.map(\.rect) + (check.white.map { [$0.rect] } ?? []))
        var labs = try ChartScanAnalysis.lab(samples, icc: icc)
        var white = check.paperWhite
        var whiteMeasured = false
        if check.white != nil, let measured = labs.popLast(), measured[0] > 50 {
            white = measured
            whiteMeasured = true
        }
        let m = alignment.matrix
        return ScanCheck.Measurement(
            date: date, scan: scanName, profile: scannerICC == nil ? scan.profileName ?? "" : profileName,
            printed: labs.map { LabMath.normaliseToPaperWhite($0, white: white).map(DeltaStats.round3) }, whiteMeasured: whiteMeasured,
            resolution: (abs(m[0] * m[4] - m[1] * m[3]).squareRoot() * Double(PrintRaster.dpi)).rounded(), byHand: byHand, notes: notes)
    }
}
