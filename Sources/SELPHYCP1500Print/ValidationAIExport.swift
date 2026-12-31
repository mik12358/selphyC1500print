import Foundation

/// One Markdown file with everything an AI needs to interpret a validation session on its own:
/// what to answer and in which order, the context, the method, the rules for reading the numbers,
/// the app's own conclusions (to be checked) and every measurement. Numbers only: no scans, no
/// photographs, no file names of the user's pictures.
enum ValidationAIExport {
    static let fileName = "SELPHY validation for AI.md"

    struct Context {
        var appVersion: String
        var date: Date
        var printerProfileName: String?
        var paper: String?
    }

    static func markdown(session data: ValidationSessionData, models: [ChartVariant: [MeasuredPatch]],
                         findings: ValidationFindings, context: Context) -> String {
        let results = data.chartResults
        let w = ReportWording.report
        func f(_ v: Double, _ digits: Int = 2) -> String { String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), v) }
        func lab(_ v: [Double]?) -> String { v.map { $0.count == 3 ? "\(f($0[0], 1)) / \(f($0[1], 1)) / \(f($0[2], 1))" : "–" } ?? "–" }
        func hex(_ d: Data?) -> String { d.map { $0.map { String(format: "%02x", $0) }.joined() } ?? "unknown" }
        let dateFormatter = ISO8601DateFormatter()
        dateFormatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        dateFormatter.timeZone = .current

        var lines: [String] = []
        lines += ["# SELPHY CP1500 print validation: data for analysis", "",
                  "Exported by SELPHY CP1500 Print \(context.appVersion) on \(dateFormatter.string(from: context.date)). "
                  + "This file is self-contained: everything needed to interpret the session is below.", ""]

        // MARK: Instructions
        lines += ["## Instructions for the AI reading this file", "",
                  "You are asked to interpret a physical validation of colour printing on a Canon SELPHY CP1500 (dye-sublimation photo printer). "
                  + "The app pre-corrects photos with the printer's ICC profile before printing; this session printed a test chart in several variants, "
                  + "measured the prints with a flatbed scanner, and compared photographs by eye. Use only the data in this file; do not assume other measurements.", "",
                  "Answer in the language the user writes to you in, in this order:", "",
                  "1. **Summary** (at most about 12 lines): the recommended way to obtain the most faithful prints with this printer: pre-correction or not, "
                  + "rendering intent, the printer's Image Optimize setting, and anything else the data support (for example on shadows, neutrals or "
                  + "saturated colours). For each recommendation give the numbers that support it and how certain it is (strong, moderate, weak), "
                  + "taking into account the rules below.",
                  "2. **Detailed report**: effect of the correction; choice of intent; Image Optimize; neutrals and colour casts; shadows; highlights and "
                  + "near-whites; saturated and out-of-gamut colours; skin tones; sheet uniformity; agreement with the profile's own prediction; quality "
                  + "of the scanner chain; the photographs judged by eye; anomalies; and what to test next to remove the main uncertainties.", "",
                  "Cite the numbers from this file for every claim. Check the app's own conclusions (section \"Conclusions computed by the app\") against "
                  + "the data instead of repeating them; say so where you disagree. Keep apart what the measurements show and what is a hypothesis.", ""]

        // MARK: Context
        lines += ["## Context", ""]
        lines.append("- Printer: Canon SELPHY CP1500, printing through AirPrint from the app, at the printer's own raster (300 dpi, 8-bit sRGB).")
        lines.append("- Printer profile: " + (context.printerProfileName ?? "unknown") + " (SHA-256 " + hex(data.printerProfileDigest) + ").")
        lines.append("- Paper: " + (context.paper ?? "borderless Postcard (100 x 148 mm) for every sheet") + ".")
        lines.append("- Scanner profile: " + (data.scannerProfileName.map { $0 + " (SHA-256 " + hex(data.scannerProfileDigest) + ")" }
                                             ?? "none chosen; the profile embedded in each scan was used") + ".")
        lines.append("- ColorChecker reference: \(ReferenceSet.inEnglish(data.reference.title)).")
        let printedDates = data.printed.values.map(\.date)
        if let first = printedDates.min(), let last = printedDates.max() {
            lines.append("- Printed from \(dateFormatter.string(from: first)) to \(dateFormatter.string(from: last)); the prints rest at least 24 hours before scanning.")
        }
        lines += ["", "Print order and key (the codes are written on the sheets; the variants were unknown while scanning and judging):", "", "```csv",
                  ValidationPlan.keyCSV(data.plan).trimmingCharacters(in: .whitespacesAndNewlines), "```", ""]
        lines += ["Chart variants:", ""]
        for variant in ChartVariant.allCases {
            lines.append("- **\(variant.rawValue)**: \(variant.reportDescription).")
        }
        lines.append("")

        // MARK: Method
        lines += ["## Method", "",
                  "- The chart (1181 x 1748 px, 100 x 148 mm) holds the 24 ColorChecker colours as sRGB values, an 11-step grey ramp, 10 near-black steps "
                  + "(sRGB 0 to 48), the six primaries and secondaries at 100% and 50%, six skin tones, six nature colours, four mid-greys (sRGB 128) near the "
                  + "corners for uniformity, white paper areas and four corner marks.",
                  "- The intended colour of each patch is its sRGB value converted to CIELAB D50 (relative colorimetric). The corrected variants were "
                  + "converted to the printer profile by the app (LittleCMS, 16-bit) with the named intent; the originals were printed as they are.",
                  "- Each print was scanned on a flatbed, read through the scanner profile, located automatically from the corner marks, and sampled in "
                  + "the inner 60% of each patch (median of 196 points). Measured CIELAB values are paper-relative: the paper white of each sheet (median "
                  + "of the white areas) is mapped to L* 100, a* 0, b* 0, so differences in paper tint are not counted.",
                  "- dE00 is CIEDE2000. The model prediction is the printer profile's A2B (relative colorimetric) applied to the values sent to the "
                  + "printer, paper-relative: what the profile says the print should measure.",
                  "- The scanner chain was checked on a physical ColorChecker against its published reference values (below), once before printing and "
                  + "again on measuring day.",
                  "- Photographs: each photo sheet holds the same picture twice, original and corrected (Perceptual), in an order unknown to the judge; "
                  + "the judge chose the half closer to the photo on a calibrated screen, on a neutral grey surround, under daylight.", ""]

        // MARK: Rules
        lines += ["## Rules for reading the numbers", "",
                  "- dE00 bands commonly used for prints: below 1 not visible; 1-2 visible only side by side to a trained eye; 2-4 small, visible side by "
                  + "side; 4-6 clearly visible; above 6 large. The figures here include the scanner's own error.",
                  "- Scanner error: the mean dE00 of the scanner chain on the ColorChecker. Absolute dE00 values carry an error of about that size; "
                  + "comparisons of the **same patch on two sheets** largely cancel it, because the error of a scanner and profile is mostly systematic.",
                  String(format: "- Paired comparisons: a patch is closer or further when its dE00 changes by more than %.1f; a comparison has a verdict "
                         + "only when at least twice as many patches move one way as the other and the mean changes by at least %.1f.",
                         ValidationFindings.patchChange, ValidationFindings.minimumMeanChange),
                  String(format: "- Measurable patches: a scanner cannot see below a certain lightness (its floor). Patches with an intended L* below "
                         + "the floor plus %.0f are left out of the paired comparisons and of the comparison with the model; their dE00 shows the "
                         + "scanner, not the print.", ValidationFindings.floorMargin),
                  "- V0 and V4 are the same file, as are V1 and V3: their differences measure Image Optimize plus the repeatability of printing and "
                  + "scanning (one sheet each).",
                  "- One sheet per variant and no repeats: treat single-patch differences with caution; consistent patterns over many patches, and "
                  + "results confirmed by both pairs (V0 -> V1 and V4 -> V3), are stronger evidence.",
                  "- A scanner profile made from a ColorChecker (pigments) can read dye-sublimation prints differently (metamerism): a difference that "
                  + "is the same on every variant, the original included, cannot be told apart from a difference of the printer by this method.",
                  "- Gates (declared before printing): G1 V1 mean < V0 mean and V1 p95 <= V0 p95; G1b patches improved / worsened by more than 0.5 "
                  + "(worsened at most a quarter of the improved, plus one); G2 neutral axis C* p95 <= 3 from L* 25 up in V1; G3 V3 worse than V1 by "
                  + "more than 1 dE00 (Image Optimize acts on this route); G4 the four mid-greys of a sheet within 1 dE00 of each other.", ""]

        // MARK: Conclusions of the app
        lines += ["## Conclusions computed by the app (to be checked)", ""]
        lines += findings.advice(w).map { "- " + $0.text } + findings.limits(w).map { "- " + $0.text } + [""]
        lines += findings.markdownInDepth()

        // MARK: Summaries
        if !results.isEmpty {
            lines += ["## Summary per variant (all patches)", "",
                      "| Variant | Sheet | Mean | Median | P95 | Max | Neutral C* p95 | Near-black steps told apart | Uniformity max | Paper white (absolute L*/a*/b*) | Scan resolution (dpi) | Model mean |",
                      "|---|---|---|---|---|---|---|---|---|---|---|---|"]
            for variant in ChartVariant.allCases {
                guard let r = results[variant] else { continue }
                let s = r.summary
                let code = data.plan.first { $0.chartVariant == variant }?.code ?? "–"
                let model = models[variant.modelVariant].map { ScanSummary.make($0).all.mean }
                lines.append("| \(variant.rawValue) | \(code) | \(f(s.all.mean)) | \(f(s.all.median)) | \(f(s.all.p95)) | \(f(s.all.max)) | "
                             + "\(s.neutralChromaP95.map { f($0) } ?? "–") | \(s.darkStepsDistinguishable)/\(s.darkStepsTotal) | "
                             + "\(s.uniformityMax.map { f($0) } ?? "–") | \(lab(r.paperWhiteLab)) | \(r.scanResolution.map { f($0, 0) } ?? "–") | "
                             + "\(model.map { f($0) } ?? "–") |")
            }
            lines.append("")
            let groups = ChartScanResult.groupOrder
            let labels = ChartVariant.allCases.filter { results[$0] != nil }
            lines += ["## Mean dE00 by patch group", "", "| Group | " + labels.map(\.rawValue).joined(separator: " | ") + " |",
                      "|---|" + String(repeating: "---|", count: labels.count)]
            for g in groups {
                lines.append("| \(g) | " + labels.map { results[$0]?.summary.groups[g].map { f($0.mean) } ?? "–" }.joined(separator: " | ") + " |")
            }
            lines.append("")
            lines += ["## Gates", "", "| Gate | Result | Detail |", "|---|---|---|"]
            for gate in ValidationReport.gates(results) {
                lines.append("| \(gate.name) | \(gate.passed ? "PASS" : "FAIL") | \(gate.detail) |")
            }
            lines.append("")
        }

        // MARK: Scanner checks
        let names = data.reference.patches.map(\.name)
        for (title, check) in [("before printing", data.scannerCheck), ("on measuring day", data.againCheck)] {
            guard let check else { continue }
            lines += ["## Scanner check on the ColorChecker, \(title)", "",
                      "Profile used: \(check.profileUsed). dE00 mean \(f(check.summary.mean)), median \(f(check.summary.median)), p95 \(f(check.summary.p95)), max \(f(check.summary.max))."
                      + (check.alternativeProfile.map { other in check.alternativeMean.map { " With the \(other) instead: mean \(f($0))." } ?? "" } ?? ""), ""]
            let notes = check.diagnosis(patchNames: names, w).map(\.text)
            if !notes.isEmpty { lines += notes.map { "- " + $0 } + [""] }
            lines += ["| # | Patch | Reference L*/a*/b* | Measured L*/a*/b* | dE00 |", "|---|---|---|---|---|"]
            for i in check.measuredLab.indices {
                lines.append("| \(i + 1) | \(names.indices.contains(i) ? names[i] : "") | \(lab(check.referenceLab.indices.contains(i) ? check.referenceLab[i] : nil)) | "
                             + "\(lab(check.measuredLab[i])) | \(check.de00.indices.contains(i) ? f(check.de00[i]) : "–") |")
            }
            lines.append("")
        }
        if let comparison = data.recheck(in: w) {
            lines += [String(format: "The two ColorChecker scans differ by %.2f dE00 on average (max %.2f)", locale: Locale(identifier: "en_US_POSIX"),
                             comparison.difference.mean, comparison.difference.max)
                      + (comparison.fileDifferences.isEmpty ? "." : "; the files were saved differently: " + comparison.fileDifferences.joined(separator: "; ") + "."), ""]
        }
        let differences = data.scanDifferences(in: w)
        if !differences.isEmpty {
            lines += ["Chart scans saved differently from the ColorChecker scan:", ""]
                + differences.keys.sorted().map { "- \($0): " + differences[$0]!.joined(separator: "; ") } + [""]
        }

        // MARK: Patch data
        for variant in ChartVariant.allCases {
            guard let r = results[variant] else { continue }
            let model = Dictionary((models[variant.modelVariant] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            lines += ["## Patches of \(variant.rawValue) (\(variant.reportDescription))", "",
                      "Lab values are L*/a*/b*, paper-relative. dE00 meas = measured vs intended; dE00 model = predicted vs intended; dE00 meas-model = measured vs predicted.", "",
                      "| Patch | Group | Name | sRGB | Intended | Measured | Predicted | dE00 meas | dE00 model | dE00 meas-model | Measurable |",
                      "|---|---|---|---|---|---|---|---|---|---|---|"]
            for p in r.patches {
                let predicted = model[p.id]
                lines.append("| \(p.id) | \(p.group) | \(p.name) | \(p.srgb.map(String.init).joined(separator: ",")) | \(lab(p.intendedLab)) | \(lab(p.measuredLab)) | "
                             + "\(lab(predicted?.measuredLab)) | \(f(p.de00)) | \(predicted.map { f($0.de00) } ?? "–") | "
                             + "\(predicted.map { f(LabMath.deltaE00(p.measuredLab, $0.measuredLab)) } ?? "–") | \(findings.isMeasurable(p) ? "yes" : "no") |")
            }
            lines.append("")
        }

        // MARK: Photographs and notes
        let judged = data.visual.filter { $0.choice != .notJudged || !$0.notes.isEmpty }
        lines += ["## Photographs judged by eye", ""]
        if judged.isEmpty {
            lines.append("None judged.")
        } else {
            lines += ["| Photo | Closer to the screen | Notes |", "|---|---|---|"]
            for v in judged {
                lines.append("| \(v.photoRole) | \(v.choice.reportText) | \(v.notes.replacingOccurrences(of: "\n", with: " ")) |")
            }
        }
        lines.append("")
        let record = data.record.trimmingCharacters(in: .whitespacesAndNewlines)
        lines += ["## Session notes written by the user", "", record.isEmpty ? "None." : record, ""]
        return lines.joined(separator: "\n")
    }
}
