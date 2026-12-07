import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The measuring steps of the assistant (session 3): the chart scans, the photographs judged by
/// eye and the report.
extension ValidationAssistantView {
    // MARK: Chart scans

    var scans: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("Scan every chart print at least 24 hours after printing, flat under the lid, glossy side down, always the same way, with the same settings as the ColorChecker, at 300 dpi (150 at least). The whole print with its four corner marks must be in the scan; the orientation does not matter, the alignment is found from the marks. Name the files by code (P05.tif or P05.png): newer charts carry their code in the bottom margin."))
            restNotice
            if model.data.scannerCheck != nil, model.data.againCheck == nil {
                note(tr("Scan the ColorChecker again first (previous step): it shows whether the settings are still those of the scanner check."))
            }
            let charts = model.data.plan.filter { $0.chartVariant != nil }
            if charts.isEmpty {
                note(tr("Make the print order first (step Files to print)."))
            } else {
                GroupBox(tr("Chart prints")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(charts) { item in
                            HStack {
                                Text(item.code).font(.body.monospacedDigit().bold()).frame(width: 44, alignment: .leading)
                                if let entry = model.data.scans[item.code] {
                                    Text(entry.name).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if let result = entry.result {
                                        Text(String(format: "ΔE00 %.2f", result.summary.all.mean)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                    } else if let error = entry.error {
                                        Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).lineLimit(2)
                                    }
                                } else {
                                    Text(tr("no scan")).foregroundStyle(.secondary)
                                    Spacer()
                                }
                                Button(tr("Choose…")) { chooseScan(item.code) }
                            }
                            if let differences = model.data.scanDifferences[item.code] {
                                Label(trf("Saved differently from the ColorChecker scan: %@.", differences.joined(separator: "; ")),
                                      systemImage: "exclamationmark.triangle")
                                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                            }
                            if let result = model.data.scans[item.code]?.result {
                                if result.resolutionTooLow, let dpi = result.scanResolution {
                                    Label(trf("Scanned at %.0f dpi: below the minimum of %.0f dpi, scan it again at 300 dpi.", dpi, ChartScanResult.minimumResolution),
                                          systemImage: "exclamationmark.triangle")
                                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                                }
                                DisclosureGroup(tr("Details")) {
                                    chartScanDetail(item.code, result)
                                }
                                .font(.callout)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                HStack {
                    Button(tr("Take them from a folder…")) {
                        if let folder = chooseFolder(prompt: tr("Use this folder")) {
                            model.message = trf("%d scans found by their code.", model.matchScans(in: folder))
                        }
                    }
                    Button(tr("Analyse")) { Task { await model.analyseScans() } }
                        .disabled(!charts.contains { model.data.scans[$0.code] != nil })
                        .keyboardShortcut(.return, modifiers: [.command])
                }
                if model.data.scannerCheck == nil {
                    note(tr("Without the scanner check the measured values carry an unknown error; the comparison between variants still holds."))
                }
            }
        }
    }

    /// What the analysis of one chart scan found, without naming its variant (the key is still sealed).
    @ViewBuilder
    func chartScanDetail(_ code: String, _ result: ChartScanResult) -> some View {
        let all = result.summary.all
        VStack(alignment: .leading, spacing: 10) {
            Text(String(format: "ΔE00 mean %.2f · median %.2f · 95th pct %.2f · max %.2f", all.mean, all.median, all.p95, all.max))
                .font(.body.monospacedDigit())
            let verdict = result.verdict
            Label(verdict.text, systemImage: verdict.symbol).foregroundStyle(verdict.colour)
            if let check = model.data.againCheck ?? model.data.scannerCheck, check.isTrustworthy {
                note(trf("These figures include the error of the scanner chain (ΔE00 %.2f on the ColorChecker): differences between sheets smaller than about %.1f are not interpreted.",
                         check.summary.mean, check.resolution))
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                GridRow {
                    Text(tr("Group")).bold()
                    Text(tr("Mean")).bold()
                    Text(tr("Max")).bold()
                }
                ForEach(ChartScanResult.groupOrder.filter { result.summary.groups[$0] != nil }, id: \.self) { group in
                    let s = result.summary.groups[group]!
                    GridRow {
                        Text(ChartScanResult.groupTitle(group))
                        Text(String(format: "%.2f", s.mean)).monospacedDigit()
                        Text(String(format: "%.2f", s.max)).monospacedDigit()
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("The five patches furthest from the intended colour (left intended, right measured):")).bold()
                ForEach(result.worstPatches(5), id: \.id) { patch in
                    HStack(spacing: 8) {
                        HStack(spacing: 0) {
                            Rectangle().fill(LabColour.color(patch.intendedLab))
                            Rectangle().fill(LabColour.color(patch.measuredLab))
                        }
                        .frame(width: 56, height: 22)
                        .overlay(Rectangle().stroke(Color.secondary.opacity(0.4)))
                        Text(verbatim: "\(ChartScanResult.groupTitle(patch.group)) · \(patch.name)")
                        Spacer()
                        Text(String(format: "ΔE00 %.1f", patch.de00)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 520)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                if let c = result.summary.neutralChromaP95 {
                    Text(trf("Greys: chroma C* %.1f at the 95th percentile (3 or less looks neutral).", c))
                }
                Text(trf("Near-blacks: %d of %d steps told apart.", result.summary.darkStepsDistinguishable, result.summary.darkStepsTotal))
                if let u = result.summary.uniformityMax {
                    Text(trf("Sheet uniformity: the four mid-greys differ by up to %.2f ΔE00 (below 1 is even).", u))
                }
                if result.paperWhiteLab.count == 3 {
                    Text(trf("Paper white: L* %.1f, a* %.1f, b* %.1f (the measurements are relative to it).",
                             result.paperWhiteLab[0], result.paperWhiteLab[1], result.paperWhiteLab[2]))
                }
                if let dpi = result.scanResolution {
                    Text(trf("Scan resolution: %.0f dpi, measured from the corner marks.", dpi))
                }
            }
            .font(.callout)
            if let image = model.alignmentImages[code] {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 460)
                note(tr("Pink circles: the corner marks found. Blue frames: the area measured on each patch. Every frame must sit inside its patch."))
            } else {
                Button(tr("Show the alignment")) { Task { await model.showAlignment(code) } }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func chooseScan(_ code: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.scanTypes
        panel.message = trf("Scan of the print %@", code)
        if panel.runModal() == .OK, let url = panel.url { model.setScan(url, code: code) }
    }

    // MARK: Photographs

    var visual: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("Each photograph sheet holds the same picture twice, in two halves (top and bottom, or left and right for an upright picture). Look at it under neutral light (daylight from a window, not direct sun) and compare both halves with the photo on the screen, shown here on the neutral middle grey (better still in the full-screen view, on the same grey). Which half is closer?"))
            let roles = PhotoRole.known.filter { role in model.data.plan.contains { $0.content.photoRole == role } }
            if roles.isEmpty {
                note(tr("No photographs in the print order."))
            }
            ForEach(roles) { role in
                visualRow(role)
            }
        }
    }

    /// The photograph as the screen shows it, on the preview's middle grey, with the full-screen
    /// view (original, on the same grey) a click away: the print is compared with this.
    @ViewBuilder
    func photoOnGrey(_ role: PhotoRole) -> some View {
        if let url = model.data.photos.first(where: { $0.role == role })?.url {
            HStack(alignment: .bottom, spacing: 12) {
                GreyPhotoView(url: url)
                    .frame(width: 320, height: 230)
                Button(tr("Full screen on grey")) {
                    let all = PhotoRole.known.compactMap { r in model.data.photos.first { $0.role == r }?.url }
                    FullScreenController.shared.open(settings: settings, photos: all.isEmpty ? [url] : all, current: url, mode: .original)
                }
                .help(tr("The photo as it is, on the middle grey of the whole screen. Esc closes it."))
            }
        }
    }

    /// The sheet of a photograph printed as a pair: its code and whether the corrected copy is the first half.
    func pairSheet(for role: PhotoRole) -> (code: String, correctedFirst: Bool)? {
        for item in model.data.plan {
            if case .photoPair(role, let correctedFirst) = item.content { return (item.code, correctedFirst) }
        }
        return nil
    }

    func codes(for role: PhotoRole) -> (original: String, corrected: String)? {
        var original: String?, corrected: String?
        for item in model.data.plan {
            if case .photo(role, let isCorrected) = item.content {
                if isCorrected { corrected = item.code } else { original = item.code }
            }
        }
        guard let original, let corrected else { return nil }
        return (original, corrected)
    }

    @ViewBuilder
    func visualRow(_ role: PhotoRole) -> some View {
        if let index = model.data.visual.firstIndex(where: { $0.photoRole == role.rawValue }), let sheet = pairSheet(for: role) {
            // The halves are named by position only: the choice is made blind and decoded with the plan.
            GroupBox(trf("%@ · sheet %@", role.title, sheet.code)) {
                VStack(alignment: .leading, spacing: 8) {
                    photoOnGrey(role)
                    Picker(tr("Closer to the screen"), selection: Binding<String>(
                        get: {
                            switch model.data.visual[index].choice {
                            case .corrected: sheet.correctedFirst ? "first" : "second"
                            case .original: sheet.correctedFirst ? "second" : "first"
                            case .same: "same"
                            case .notJudged: ""
                            }
                        },
                        set: { value in
                            let correctedValue = sheet.correctedFirst ? "first" : "second"
                            model.data.visual[index].choice = switch value {
                            case "same": .same
                            case "first", "second": value == correctedValue ? .corrected : .original
                            default: .notJudged
                            }
                        })) {
                        Text(tr("Not judged yet")).tag("")
                        Text(tr("Top or left half")).tag("first")
                        Text(tr("Bottom or right half")).tag("second")
                        Text(tr("No visible difference")).tag("same")
                    }
                    .pickerStyle(.radioGroup)
                    TextField(tr("Notes: skin tones, shadows, colour cast…"), text: $model.data.visual[index].notes, axis: .vertical)
                        .lineLimit(2...4)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if let index = model.data.visual.firstIndex(where: { $0.photoRole == role.rawValue }), let pair = codes(for: role) {
            // Shown by code, in code order: the choice is made blind and decoded with the plan.
            let shown = [pair.original, pair.corrected].sorted()
            GroupBox(role.title) {
                VStack(alignment: .leading, spacing: 8) {
                    photoOnGrey(role)
                    Picker(tr("Closer to the screen"), selection: Binding<String>(
                        get: {
                            switch model.data.visual[index].choice {
                            case .corrected: pair.corrected
                            case .original: pair.original
                            case .same: "same"
                            case .notJudged: ""
                            }
                        },
                        set: { value in
                            model.data.visual[index].choice = value == pair.corrected ? .corrected
                                : (value == pair.original ? .original : (value == "same" ? .same : .notJudged))
                        })) {
                        Text(tr("Not judged yet")).tag("")
                        ForEach(shown, id: \.self) { code in Text(trf("Print %@", code)).tag(code) }
                        Text(tr("No visible difference")).tag("same")
                    }
                    .pickerStyle(.radioGroup)
                    TextField(tr("Notes: skin tones, shadows, colour cast…"), text: $model.data.visual[index].notes, axis: .vertical)
                        .lineLimit(2...4)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Report

    var reportView: some View {
        VStack(alignment: .leading, spacing: 12) {
            let results = model.data.chartResults
            if !results.isEmpty {
                GroupBox(tr("Chart prints (ΔE00, paper-relative)")) {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                        GridRow {
                            Text(tr("Variant")).bold()
                            Text(tr("Mean")).bold()
                            Text(tr("Median")).bold()
                            Text(tr("95th pct")).bold()
                            Text(tr("Neutral C* p95")).bold()
                            Text(tr("Dark steps")).bold()
                            Text(tr("Model")).bold().help(tr("What the printer profile's own model predicts for the same chart."))
                        }
                        ForEach(ChartVariant.allCases.filter { results[$0] != nil }) { variant in
                            let s = results[variant]!.summary
                            GridRow {
                                Text(variant.title).lineLimit(1)
                                Text(ValidationReport.format(s.all.mean))
                                Text(ValidationReport.format(s.all.median))
                                Text(ValidationReport.format(s.all.p95))
                                Text(ValidationReport.format(s.neutralChromaP95))
                                Text("\(s.darkStepsDistinguishable)/\(s.darkStepsTotal)")
                                Text(ValidationReport.format(model.models[variant]?.all.mean)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.callout.monospacedDigit())
                    .padding(.vertical, 4)
                }
                GroupBox(tr("Gates (declared before printing)")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(ValidationReport.gates(results), id: \.name) { gate in
                            HStack(alignment: .top) {
                                Image(systemName: gate.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(gate.passed ? Color.green : Color.red)
                                    .accessibilityLabel(gate.passed ? tr("Passed") : tr("Not passed"))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(gate.name)
                                    Text(gate.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if model.data.mode == .scanner {
                note(tr("No chart scan analysed yet."))
            }
            GroupBox(tr("REPORT.md")) {
                ScrollView {
                    Text(model.report)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 220, maxHeight: 360)
            }
            HStack {
                Button(tr("Export the report…")) {
                    if let folder = chooseFolder(prompt: tr("Export here")) { Task { await model.exportReport(to: folder) } }
                }
                Button(tr("Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.report, forType: .string)
                }
            }
            note(tr("The export also writes the per-variant results in the format of the project's Python tools (validation/report.py can merge them), the scanner check and the key of the print order. Do not share scans or personal photographs."))
        }
        .task(id: model.data) { await model.updateReport() }
    }
}

extension ChartVerdict {
    var colour: Color {
        switch self {
        case .veryClose, .close: .green
        case .visible, .far: .orange
        }
    }
}

/// A Lab colour (D50) shown on screen, colour-managed by the system.
enum LabColour {
    static let space = CGColorSpace(labWhitePoint: [0.9642, 1, 0.8249], blackPoint: [0, 0, 0], range: [-128, 127, -128, 127])

    static func color(_ lab: [Double]) -> Color {
        guard lab.count == 3, let space,
              let colour = CGColor(colorSpace: space, components: [CGFloat(lab[0]), CGFloat(lab[1]), CGFloat(lab[2]), 1]) else {
            return .gray
        }
        return Color(cgColor: colour)
    }
}

/// A photograph fitted on the middle grey of the preview (#777777), colour-managed as on screen.
struct GreyPhotoView: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            ThemePalette.middleGrey
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fit)
                    .padding(14)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: url) {
            let target = url
            image = await Task.detached(priority: .utility) {
                target.withSecurityScope { Thumbnail.make(url: $0, maxPixel: 900) }
            }.value
        }
        .accessibilityHidden(true)
    }
}
