import CryptoKit
import Foundation

/// What a scan file says about how it was saved: the settings that change the measured colours.
/// `dpi` is the resolution written in the file, kept for the record only.
struct ScanFileInfo: Codable, Equatable, Sendable {
    var bitsPerComponent: Int
    var dpi: Double?
    var profileName: String?
    /// SHA-256 of the embedded profile (hex); nil when the file has none.
    var profileDigest: String?

    init(bitsPerComponent: Int, dpi: Double?, profileName: String?, embeddedICC: Data?) {
        self.bitsPerComponent = bitsPerComponent
        self.dpi = dpi
        self.profileName = profileName
        profileDigest = embeddedICC.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
    }

    /// The differences from `reference`, in words; empty when the files were saved the same way.
    func differences(from reference: ScanFileInfo, _ w: ReportWording = .interface) -> [String] {
        var out: [String] = []
        if bitsPerComponent != reference.bitsPerComponent {
            out.append(w.trf("%d bits per channel instead of %d", bitsPerComponent, reference.bitsPerComponent))
        }
        if profileDigest != reference.profileDigest {
            if profileName != nil, profileName == reference.profileName {
                out.append(w.tr("another embedded profile with the same name"))
            } else {
                out.append(w.trf("embedded profile “%@” instead of “%@”", profileName ?? w.tr("none"), reference.profileName ?? w.tr("none")))
            }
        }
        // The resolution written in the file is not compared: scanning software derives it from
        // its "printed size" (VueScan: Output > Printed size), not from the scan resolution, so
        // a ColorChecker and a small print scanned alike get different values; and the
        // resolution does not change the measured colours. Chart scans measure their real
        // resolution from the corner marks instead (ChartScanResult.scanResolution).
        return out
    }
}

/// One observation of the scanner check: what looks right or wrong, and what to change.
struct ScannerFinding: Equatable, Sendable {
    var isProblem: Bool
    var text: String
}

extension ScannerCheckResult {
    /// Patches whose reference is a grey (C* below 3).
    private var neutralIndices: [Int] { referenceLab.indices.filter { LabMath.chroma(referenceLab[$0]) < 3 } }

    /// Grey cast of the measured neutrals against their references (mean a*, b* difference).
    var neutralCast: (a: Double, b: Double)? {
        let indices = neutralIndices
        guard !indices.isEmpty else { return nil }
        let n = Double(indices.count)
        let a = indices.map { measuredLab[$0][1] - referenceLab[$0][1] }.reduce(0, +) / n
        let b = indices.map { measuredLab[$0][2] - referenceLab[$0][2] }.reduce(0, +) / n
        return (a, b)
    }

    /// Lightness of the lightest and darkest grey, measured and reference.
    var tone: (white: Double, whiteReference: Double, black: Double, blackReference: Double)? {
        let indices = neutralIndices
        guard let white = indices.max(by: { referenceLab[$0][0] < referenceLab[$1][0] }),
              let black = indices.min(by: { referenceLab[$0][0] < referenceLab[$1][0] }), white != black else { return nil }
        return (measuredLab[white][0], referenceLab[white][0], measuredLab[black][0], referenceLab[black][0])
    }

    /// Median of measured C* / reference C* over the clearly coloured patches (C* above 20).
    var chromaRatio: Double? {
        let ratios = referenceLab.indices.filter { LabMath.chroma(referenceLab[$0]) > 20 }
            .map { LabMath.chroma(measuredLab[$0]) / LabMath.chroma(referenceLab[$0]) }
        return ratios.isEmpty ? nil : DeltaStats.percentile(ratios, 50)
    }

    static let castLimit = 2.0
    static let toneLimit = 3.0
    static let chromaLimits = (low: 0.87, high: 1.15)

    /// What the measured patches say about the settings of the scan, problems first.
    func diagnosis(patchNames: [String], _ w: ReportWording = .interface) -> [ScannerFinding] {
        var out: [ScannerFinding] = []
        if readAsSRGB == true {
            out.append(ScannerFinding(isProblem: true, text: w.tr("Neither a scanner profile nor an embedded profile: the values were read as sRGB. Embed the output profile in the scan or choose the scanner profile.")))
        }
        if let info = scanInfo, info.bitsPerComponent < 16 {
            out.append(ScannerFinding(isProblem: true, text: w.trf("The scan has %d bits per channel: save it as a 48-bit (16 bits per channel) TIFF or PNG.", info.bitsPerComponent)))
        }
        if let clipped = clippedPatches, !clipped.isEmpty {
            let names = clipped.compactMap { patchNames.indices.contains($0) ? patchNames[$0] : nil }.joined(separator: ", ")
            out.append(ScannerFinding(isProblem: true, text: w.trf("Clipped channels in %d patches (%@): the output colour space is too small for them, or the exposure is off. Choose a wide output colour space such as ProPhoto RGB.", clipped.count, names)))
        }
        if let cast = neutralCast {
            let size = (cast.a * cast.a + cast.b * cast.b).squareRoot()
            out.append(size > Self.castLimit
                ? ScannerFinding(isProblem: true, text: w.trf("The greys have a colour cast (a* %+.1f, b* %+.1f): check that the colour balance is None and the brightness of each channel is 1, as when the scanner was profiled.", cast.a, cast.b))
                : ScannerFinding(isProblem: false, text: w.trf("The greys are neutral (cast %.1f).", size)))
        }
        if let tone {
            let off = abs(tone.white - tone.whiteReference) > Self.toneLimit || abs(tone.black - tone.blackReference) > Self.toneLimit
            out.append(off
                ? ScannerFinding(isProblem: true, text: w.trf("White L* %.1f instead of %.1f, black L* %.1f instead of %.1f: the tone curve differs from the one the profile was made for (curve, brightness, automatic levels), or the profile was made on other data.", tone.white, tone.whiteReference, tone.black, tone.blackReference))
                : ScannerFinding(isProblem: false, text: w.trf("White and black are where they should be (L* %.1f and %.1f).", tone.white, tone.black)))
        }
        if let ratio = chromaRatio {
            if ratio > Self.chromaLimits.high {
                out.append(ScannerFinding(isProblem: true, text: w.trf("The colours are %.0f%% more saturated than they should be: the saturation setting, the output colour space read wrongly, or a scanner profile applied twice or made on other data.", (ratio - 1) * 100)))
            } else if ratio < Self.chromaLimits.low {
                out.append(ScannerFinding(isProblem: true, text: w.trf("The colours are %.0f%% less saturated than they should be: the saturation setting, or the scanner profile not applied.", (1 - ratio) * 100)))
            } else {
                out.append(ScannerFinding(isProblem: false, text: w.trf("The saturation is right (%.0f%% of the reference).", ratio * 100)))
            }
        }
        return out.filter(\.isProblem) + out.filter { !$0.isProblem }
    }
}

/// The ColorChecker scanned again on measuring day, against the first scanner check.
struct RecheckComparison: Equatable, Sendable {
    /// dE00 between the two scans, patch by patch.
    var difference: DeltaStats
    var meanChange: Double
    var fileDifferences: [String]
    var sameProfile: Bool

    /// Two scans of the same chart with the same settings agree within this (flatbed repeatability).
    static let repeatLimit = 1.0

    var isSame: Bool { difference.mean <= Self.repeatLimit && fileDifferences.isEmpty && sameProfile }

    init?(first: ScannerCheckResult?, again: ScannerCheckResult?, _ w: ReportWording = .interface) {
        guard let first, let again, first.referenceID == again.referenceID,
              first.measuredLab.count == again.measuredLab.count, !first.measuredLab.isEmpty else { return nil }
        difference = DeltaStats(zip(first.measuredLab, again.measuredLab).map { LabMath.deltaE00($0, $1) })
        meanChange = again.summary.mean - first.summary.mean
        if let a = again.scanInfo, let b = first.scanInfo { fileDifferences = a.differences(from: b, w) } else { fileDifferences = [] }
        sameProfile = first.profileUsed == again.profileUsed
    }
}

/// What a scanner profile says about itself: whether its curves are linear, and how well it
/// reproduces the measurements it was made from (ArgyllCMS keeps them in the `targ` tag).
struct ScannerProfileCheck: Equatable, Sendable {
    /// Matrix profile whose three tone curves are identity: right only for linear scan data.
    var identityCurves: Bool
    /// dE00 of the profile on its own measurements, when it carries them.
    var selfFit: DeltaStats?

    /// A profile that misses its own patches by more than this cannot measure anything.
    static let suspiciousSelfFit = 4.0

    var isSuspicious: Bool { (selfFit?.mean ?? 0) > Self.suspiciousSelfFit }

    static func inspect(_ icc: Data) -> ScannerProfileCheck {
        let tags = ICCTags(icc)
        let identity = !tags.has("A2B0") && ["rTRC", "gTRC", "bTRC"].allSatisfy { tags.isIdentityCurve($0) }
        var selfFit: DeltaStats?
        if let text = tags.text("targ"), let (rgb, reference) = ownMeasurements(text),
           let measured = try? ChartScanAnalysis.lab(rgb, icc: icc) {
            selfFit = DeltaStats(zip(measured, reference).map { LabMath.deltaE00($0, $1) })
        }
        return ScannerProfileCheck(identityCurves: identity, selfFit: selfFit)
    }

    /// The device RGB (0-100, as 16-bit values) and reference Lab of a CGATS measurement table.
    static func ownMeasurements(_ text: String) -> ([UInt16], [[Double]])? {
        var format: [String] = []
        var rows: [[String]] = []
        var inFormat = false, inData = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            switch line.uppercased() {
            case "BEGIN_DATA_FORMAT": inFormat = true; continue
            case "END_DATA_FORMAT": inFormat = false; continue
            case "BEGIN_DATA": inData = true; continue
            case "END_DATA": inData = false; continue
            default: break
            }
            let tokens = ReferenceImport.cgatsTokens(line)
            if inFormat { format += tokens.map { $0.uppercased() } }
            if inData, !tokens.isEmpty { rows.append(tokens) }
        }
        func column(_ name: String) -> Int? { format.firstIndex(of: name) }
        guard let r = column("RGB_R"), let g = column("RGB_G"), let b = column("RGB_B") else { return nil }
        let xyz = [column("XYZ_X"), column("XYZ_Y"), column("XYZ_Z")]
        let lab = [column("LAB_L"), column("LAB_A"), column("LAB_B")]
        var rgb: [UInt16] = []
        var reference: [[Double]] = []
        for row in rows {
            func value(_ index: Int?) -> Double? { index.flatMap { row.indices.contains($0) ? Double(row[$0]) : nil } }
            guard let red = value(r), let green = value(g), let blue = value(b) else { return nil }
            if let x = value(xyz[0]), let y = value(xyz[1]), let z = value(xyz[2]) {
                reference.append(LabMath.xyzToLab([x / 100, y / 100, z / 100]))
            } else if let l = value(lab[0]), let a = value(lab[1]), let bb = value(lab[2]) {
                reference.append([l, a, bb])
            } else {
                return nil
            }
            rgb += [red, green, blue].map { UInt16(max(0, min(65535, ($0 / 100 * 65535).rounded()))) }
        }
        return reference.isEmpty ? nil : (rgb, reference)
    }
}

/// The tag table of an ICC profile (just what the scanner-profile check reads).
struct ICCTags {
    private let data: Data
    private var entries: [String: (offset: Int, size: Int)] = [:]

    init(_ data: Data) {
        self.data = data
        guard data.count >= 132 else { return }
        let count = Int(uint32(at: 128))
        for index in 0..<min(count, 200) {
            let base = 132 + index * 12
            guard base + 12 <= data.count else { break }
            let signature = String(decoding: data[data.startIndex + base..<data.startIndex + base + 4], as: UTF8.self)
            let offset = Int(uint32(at: base + 4)), size = Int(uint32(at: base + 8))
            if offset + size <= data.count { entries[signature] = (offset, size) }
        }
    }

    private func uint32(at offset: Int) -> UInt32 {
        data[data.startIndex + offset..<data.startIndex + offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }

    private func body(_ signature: String) -> Data? {
        guard let entry = entries[signature] else { return nil }
        return data[data.startIndex + entry.offset..<data.startIndex + entry.offset + entry.size]
    }

    func has(_ signature: String) -> Bool { entries[signature] != nil }

    /// A `curv` with no points or a gamma of 1, or a `para` of type 0 with a gamma of 1.
    func isIdentityCurve(_ signature: String) -> Bool {
        guard let entry = entries[signature], entry.size >= 12 else { return false }
        let type = String(decoding: data[data.startIndex + entry.offset..<data.startIndex + entry.offset + 4], as: UTF8.self)
        if type == "curv" {
            let count = uint32(at: entry.offset + 8)
            if count == 0 { return true }
            if count == 1, entry.size >= 14 {
                let gamma = UInt16(data[data.startIndex + entry.offset + 12]) << 8 | UInt16(data[data.startIndex + entry.offset + 13])
                return gamma == 256
            }
            return false
        }
        if type == "para", entry.size >= 16 {
            let function = UInt16(data[data.startIndex + entry.offset + 8]) << 8 | UInt16(data[data.startIndex + entry.offset + 9])
            return function == 0 && uint32(at: entry.offset + 12) == 0x0001_0000
        }
        return false
    }

    /// The ASCII of a `text` tag.
    func text(_ signature: String) -> String? {
        guard let body = body(signature), body.count > 8,
              String(decoding: body.prefix(4), as: UTF8.self) == "text" else { return nil }
        let bytes = body.dropFirst(8).prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }
}
