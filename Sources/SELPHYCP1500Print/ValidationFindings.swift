import Foundation

/// Texts that are shown in the interface (in its language) and written in the report files (in
/// English, the language of the reports). The keys are the English texts, as everywhere.
struct ReportWording: Sendable {
    /// English, whatever the interface language: the reports and the file for an AI.
    var english: Bool

    static let interface = ReportWording(english: false)
    static let report = ReportWording(english: true)

    func tr(_ key: String) -> String {
        english ? key : Localizer.shared.translate(key)
    }

    func trf(_ key: String, _ args: CVarArg...) -> String {
        if english { return String(format: key, locale: Locale(identifier: "en_US_POSIX"), arguments: args) }
        return String(format: Localizer.shared.translate(key), locale: Localizer.shared.language.locale, arguments: args)
    }
}

/// What a whole validation session says, computed once for the Report step, REPORT.md and the
/// file for an AI: which patches the scanner can measure, the paired comparisons between sheets,
/// the agreement with the profile's own model, sheet uniformity and the resulting advice.
struct ValidationFindings: Equatable, Sendable {
    /// One sheet against another, patch by patch (the same patch on two sheets: the scanner's own
    /// error is largely common to both and cancels).
    struct Pair: Equatable, Sendable {
        var from: ChartVariant
        var to: ChartVariant
        /// Patches compared (measurable ones only).
        var count: Int
        /// Mean of (dE00 on `to` - dE00 on `from`): negative means `to` is closer to the intent.
        var meanChange: Double
        /// Patches closer / further by more than `ValidationFindings.patchChange`.
        var better: Int
        var worse: Int

        enum Verdict: Equatable, Sendable { case better, worse, same }

        /// Better or worse only when the patches agree (twice as many one way as the other) and
        /// the mean moves by at least `ValidationFindings.minimumMeanChange`.
        var verdict: Verdict {
            if meanChange <= -ValidationFindings.minimumMeanChange && better >= 2 * max(worse, 1) { return .better }
            if meanChange >= ValidationFindings.minimumMeanChange && worse >= 2 * max(better, 1) { return .worse }
            return .same
        }
    }

    /// The measurements of one sheet against what the profile predicts for it.
    struct ModelOffset: Equatable, Sendable {
        var variant: ChartVariant
        var count: Int
        /// Mean dE00 between measured and predicted, and the mean differences (measured - predicted).
        var meanDeltaE: Double
        var dL: Double
        var da: Double
        var db: Double
    }

    /// The four mid-greys of one sheet (tl, tr, bl, br).
    struct Corners: Equatable, Sendable {
        var variant: ChartVariant
        var names: [String]
        var labs: [[Double]]
        var maxDifference: Double
    }

    /// A patch changes by more than this to count as better or worse (G1b of report.py).
    static let patchChange = 0.5
    /// The mean change below which two sheets are not told apart.
    static let minimumMeanChange = 0.2
    /// Patches with an intended L* below the scanner's floor plus this are not measurable.
    static let floorMargin = 4.0
    /// A floor below this is no limitation (a spectrophotometer, a very good scanner).
    static let floorThatMatters = 8.0

    /// The comparisons, in the order of the questions they answer.
    static let pairOrder: [(ChartVariant, ChartVariant)] = [(.v0, .v1), (.v4, .v3), (.v1, .v2), (.v1, .v3), (.v0, .v4)]

    /// The lightness this scanner reads for the darkest patches (median over every sheet of the
    /// near-blacks with an intended L* below 3); nil without them.
    var scannerFloor: Double?
    /// Patches with an intended L* below this are left out of the comparisons (0: none).
    var measurableFrom: Double
    var pairs: [Pair]
    var modelOffsets: [ModelOffset]
    var corners: [Corners]
    /// Mean dE00 of the scanner chain on the ColorChecker (measuring day's, else the first).
    var scannerError: Double?
    /// Photographs judged: corrected closer, original closer, no difference.
    var photos: (corrected: Int, original: Int, same: Int)

    static func == (a: ValidationFindings, b: ValidationFindings) -> Bool {
        a.scannerFloor == b.scannerFloor && a.measurableFrom == b.measurableFrom && a.pairs == b.pairs
            && a.modelOffsets == b.modelOffsets && a.corners == b.corners && a.scannerError == b.scannerError
            && a.photos == b.photos
    }

    func pair(_ from: ChartVariant, _ to: ChartVariant) -> Pair? { pairs.first { $0.from == from && $0.to == to } }

    func isMeasurable(_ patch: MeasuredPatch) -> Bool {
        patch.group != "uniformity" && patch.intendedLab[0] >= measurableFrom
    }

    static func make(results: [ChartVariant: ChartScanResult], models: [ChartVariant: [MeasuredPatch]] = [:],
                     scannerCheck: ScannerCheckResult? = nil, visual: [VisualVerdict] = []) -> ValidationFindings {
        let darks = results.values.flatMap { $0.patches.filter { $0.group == "dark" && $0.intendedLab[0] < 3 }.map { $0.measuredLab[0] } }
        let floor = darks.isEmpty ? nil : DeltaStats.percentile(darks, 50)
        let measurableFrom = floor.map { $0 >= floorThatMatters ? $0 + floorMargin : 0 } ?? 0
        func measurable(_ p: MeasuredPatch) -> Bool { p.group != "uniformity" && p.intendedLab[0] >= measurableFrom }

        var pairs: [Pair] = []
        for (from, to) in pairOrder {
            guard let a = results[from], let b = results[to] else { continue }
            let byID = Dictionary(b.patches.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let changes = a.patches.filter(measurable).compactMap { p in byID[p.id].map { $0.de00 - p.de00 } }
            guard !changes.isEmpty else { continue }
            pairs.append(Pair(from: from, to: to, count: changes.count, meanChange: changes.reduce(0, +) / Double(changes.count),
                              better: changes.filter { $0 < -patchChange }.count, worse: changes.filter { $0 > patchChange }.count))
        }

        var offsets: [ModelOffset] = []
        for variant in ChartVariant.allCases {
            guard let result = results[variant], let model = models[variant.modelVariant] else { continue }
            let byID = Dictionary(model.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let matched = result.patches.filter(measurable).compactMap { p in byID[p.id].map { (p.measuredLab, $0.measuredLab) } }
            guard !matched.isEmpty else { continue }
            let n = Double(matched.count)
            offsets.append(ModelOffset(variant: variant, count: matched.count,
                                       meanDeltaE: matched.map { LabMath.deltaE00($0.0, $0.1) }.reduce(0, +) / n,
                                       dL: matched.map { $0.0[0] - $0.1[0] }.reduce(0, +) / n,
                                       da: matched.map { $0.0[1] - $0.1[1] }.reduce(0, +) / n,
                                       db: matched.map { $0.0[2] - $0.1[2] }.reduce(0, +) / n))
        }

        var corners: [Corners] = []
        for variant in ChartVariant.allCases {
            guard let result = results[variant] else { continue }
            let greys = result.patches.filter { $0.group == "uniformity" }
            guard greys.count > 1 else { continue }
            var worst = 0.0
            for i in 0..<greys.count { for j in (i + 1)..<greys.count { worst = max(worst, LabMath.deltaE00(greys[i].measuredLab, greys[j].measuredLab)) } }
            corners.append(Corners(variant: variant, names: greys.map(\.name), labs: greys.map(\.measuredLab), maxDifference: worst))
        }

        let judged = visual.map(\.choice)
        return ValidationFindings(scannerFloor: floor, measurableFrom: measurableFrom, pairs: pairs, modelOffsets: offsets,
                                  corners: corners, scannerError: scannerCheck?.summary.mean,
                                  photos: (judged.filter { $0 == .corrected }.count, judged.filter { $0 == .original }.count,
                                           judged.filter { $0 == .same }.count))
    }

    // MARK: Advice

    /// One line of the summary.
    struct Line: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case advice, caution, note }
        var kind: Kind
        var text: String
    }

    /// The settings that give the most faithful prints, as far as the data say.
    func advice(_ w: ReportWording) -> [Line] {
        var out: [Line] = []
        if let main = pair(.v0, .v1) {
            let confirm = pair(.v4, .v3)
            switch main.verdict {
            case .better:
                var text = w.trf("Pre-correct the photos: the corrected chart is closer to the intended colours by %.1f ΔE00 on average (%d patches closer, %d further, of %d).",
                                 -main.meanChange, main.better, main.worse, main.count)
                if let confirm {
                    text += " " + (confirm.verdict == .better
                        ? w.trf("The second pair of sheets confirms it (%.1f ΔE00).", -confirm.meanChange)
                        : w.trf("The second pair of sheets does not confirm it (%+.1f ΔE00).", confirm.meanChange))
                }
                out.append(Line(kind: .advice, text: text))
            case .same:
                out.append(Line(kind: .caution, text: w.trf("The correction shows no clear measured benefit (%+.1f ΔE00; %d patches closer, %d further, of %d).",
                                                            main.meanChange, main.better, main.worse, main.count)))
            case .worse:
                out.append(Line(kind: .caution, text: w.trf("The corrected chart measures further from the intended colours than the original (%+.1f ΔE00; %d patches closer, %d further, of %d): check the profile and the printer settings before using the correction.",
                                                            main.meanChange, main.better, main.worse, main.count)))
            }
        }
        let judged = photos.corrected + photos.original + photos.same
        if judged > 0 {
            out.append(Line(kind: .note, text: w.trf("Photographs judged by eye: the corrected copy closer to the screen in %d of %d, the original in %d, no difference in %d.",
                                                     photos.corrected, judged, photos.original, photos.same)))
        }
        if let intent = pair(.v1, .v2) {
            switch intent.verdict {
            case .better:
                out.append(Line(kind: .advice, text: w.trf("Rendering intent: Relative colorimetric measures closer than Perceptual (%.1f ΔE00; %d patches closer, %d further); look at the shadows and the photographs before changing the default.",
                                                           -intent.meanChange, intent.better, intent.worse)))
            case .worse:
                out.append(Line(kind: .advice, text: w.trf("Rendering intent: keep Perceptual, it measures closer than Relative colorimetric (%.1f ΔE00; %d patches closer, %d further).",
                                                           intent.meanChange, intent.worse, intent.better)))
            case .same:
                out.append(Line(kind: .advice, text: w.trf("Rendering intent: Perceptual and Relative colorimetric measure the same (%+.1f ΔE00; %d patches closer, %d further): keep Perceptual, the intent of the photographs judged.",
                                                           intent.meanChange, intent.better, intent.worse)))
            }
        }
        let optimize = [pair(.v1, .v3), pair(.v0, .v4)].compactMap { $0 }
        if !optimize.isEmpty {
            let locale = w.english ? Locale(identifier: "en_US_POSIX") : Localizer.shared.language.locale
            let changes = optimize.map { String(format: "%+.1f", locale: locale, $0.meanChange) }
                .joined(separator: w.english ? " and " : " / ")
            if optimize.allSatisfy({ $0.verdict == .worse }) {
                out.append(Line(kind: .advice, text: w.trf("Printer Image Optimize: keep it OFF; with it ON the same file prints further from the intended colours (%@ ΔE00).", changes)))
            } else if optimize.allSatisfy({ $0.verdict == .better }) {
                out.append(Line(kind: .caution, text: w.trf("Printer Image Optimize: ON measures closer (%@ ΔE00), although the correction assumes it OFF: compare the photographs before changing it.", changes)))
            } else {
                out.append(Line(kind: .advice, text: w.trf("Printer Image Optimize: no clear effect on prints sent from the Mac (%@ ΔE00); keep it OFF, as the correction assumes.", changes)))
            }
        }
        return out
    }

    /// What limits the measurements, in plain words.
    func limits(_ w: ReportWording) -> [Line] {
        var out: [Line] = []
        if let error = scannerError {
            out.append(Line(kind: .note, text: w.trf("Scanner chain: %.1f ΔE00 on the ColorChecker. Absolute values carry this error; the paired comparisons (the same patch on two sheets) largely cancel it.", error)))
        }
        if let floor = scannerFloor, floor >= Self.floorThatMatters {
            out.append(Line(kind: .caution, text: w.trf("Shadows: this scanner reads the darkest patches as about L* %.0f, whatever the print, so the patches with an intended L* below %.0f are left out of the comparisons; the near-black results describe the scanner, not the print.",
                                                        floor, measurableFrom)))
        }
        let offsets = modelOffsets
        if offsets.isEmpty, !corners.isEmpty {
            out.append(Line(kind: .caution, text: w.tr("The profile's own prediction is not shown: the printer profile the sheets were made with is no longer the one chosen in Settings, or cannot be read. Choose it again to see it.")))
        }
        if !offsets.isEmpty {
            let n = Double(offsets.count)
            let mean = offsets.map(\.meanDeltaE).reduce(0, +) / n
            let original = offsets.first { $0.variant == .v0 } ?? offsets[0]
            if mean >= 2 {
                out.append(Line(kind: .caution, text: w.trf("Every sheet differs from the profile's own prediction by about %.1f ΔE00 (the original: L* %+.1f, a* %+.1f, b* %+.1f). The correction is built on that prediction and cannot remove this difference: it comes from this printer, paper and ink against the profile, or from the scanner reading dye prints differently from the ColorChecker.",
                                                            mean, original.dL, original.da, original.db)))
            } else {
                out.append(Line(kind: .note, text: w.trf("The sheets agree with the profile's own prediction within %.1f ΔE00 on average.", mean)))
            }
        }
        if let worst = corners.max(by: { $0.maxDifference < $1.maxDifference }), worst.maxDifference >= 1 {
            out.append(Line(kind: .caution, text: w.trf("Sheet uniformity: the four mid-greys of a sheet differ by up to %.1f ΔE00 (below 1 is even); patches far apart on the sheet differ partly because of this.", worst.maxDifference)))
        }
        out.append(Line(kind: .note, text: w.tr("One sheet per variant, measured with a scanner: a strong guide, not a certified measurement.")))
        return out
    }

    // MARK: In depth (Markdown, English)

    func markdownInDepth() -> [String] {
        var lines: [String] = []
        if !pairs.isEmpty {
            lines += ["## Paired comparisons (same patch on two sheets)", "",
                      String(format: "Measurable patches only (intended L* >= %.1f). Change = dE00 on the second sheet minus dE00 on the first; negative = closer to the intended colours. A patch counts as closer or further when it moves by more than %.1f; a verdict needs twice as many patches one way as the other and a mean change of at least %.1f.",
                             measurableFrom, Self.patchChange, Self.minimumMeanChange), "",
                      "| Comparison | Question | Patches | Mean change | Closer | Further | Verdict |", "|---|---|---|---|---|---|---|"]
            for p in pairs {
                lines.append(String(format: "| %@ -> %@ | %@ | %d | %+.2f | %d | %d | %@ |", p.from.rawValue, p.to.rawValue, Self.question(p),
                                    p.count, p.meanChange, p.better, p.worse, Self.verdictText(p.verdict)))
            }
            lines.append("")
        }
        if !modelOffsets.isEmpty {
            lines += ["## Measured against the profile's own prediction", "",
                      "The prediction is the printer profile's A2B (relative colorimetric) applied to the values sent to the printer, paper-relative. Differences = measured - predicted, on the measurable patches.", "",
                      "| Variant | Patches | Mean dE00 | dL* | da* | db* |", "|---|---|---|---|---|---|"]
            for o in modelOffsets {
                lines.append(String(format: "| %@ | %d | %.2f | %+.2f | %+.2f | %+.2f |", o.variant.rawValue, o.count, o.meanDeltaE, o.dL, o.da, o.db))
            }
            lines.append("")
        }
        if !corners.isEmpty {
            lines += ["## Sheet uniformity (the four mid-greys, sRGB 128)", "",
                      "| Variant | " + (corners.first?.names ?? []).joined(separator: " | ") + " | Max dE00 |",
                      "|---|" + String(repeating: "---|", count: (corners.first?.names.count ?? 0) + 1)]
            for c in corners {
                lines.append("| \(c.variant.rawValue) | " + c.labs.map { String(format: "L* %.1f a* %.1f b* %.1f", $0[0], $0[1], $0[2]) }.joined(separator: " | ")
                             + String(format: " | %.2f |", c.maxDifference))
            }
            lines.append("")
        }
        if let floor = scannerFloor {
            lines += ["## What the scanner can measure", "",
                      String(format: "The near-blacks (intended L* below 3) read L* %.1f (median over every sheet). ", floor)
                      + (measurableFrom > 0
                         ? String(format: "Patches with an intended L* below %.1f are therefore not measurable and are left out of the paired comparisons and of the comparison with the model (they stay in the tables above).", measurableFrom)
                         : "Every patch is measurable."), ""]
        }
        return lines
    }

    static func question(_ p: Pair) -> String {
        switch (p.from, p.to) {
        case (.v0, .v1): "does the correction help? (main result)"
        case (.v4, .v3): "does the correction help? (second pair, Image Optimize ON)"
        case (.v1, .v2): "Relative colorimetric instead of Perceptual?"
        case (.v1, .v3): "Image Optimize ON instead of OFF (corrected file)"
        case (.v0, .v4): "Image Optimize ON instead of OFF (original file)"
        default: ""
        }
    }

    static func verdictText(_ v: Pair.Verdict) -> String {
        switch v {
        case .better: "closer"
        case .worse: "further"
        case .same: "no clear difference"
        }
    }
}
