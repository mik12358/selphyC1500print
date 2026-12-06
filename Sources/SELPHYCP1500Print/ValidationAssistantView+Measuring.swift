import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The measuring steps of the assistant (session 3): the chart scans, the photographs judged by
/// eye and the report.
extension ValidationAssistantView {
    // MARK: Chart scans

    var scans: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("Scan every chart print at least 24 hours after printing, flat under the lid, glossy side down, always the same way, with the same settings as the ColorChecker. The whole print with its four corner marks must be in the scan; the orientation does not matter. Name the files by code (P05.tif or P05.png)."))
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

    func chooseScan(_ code: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.scanTypes
        panel.message = trf("Scan of the print %@", code)
        if panel.runModal() == .OK, let url = panel.url { model.setScan(url, code: code) }
    }

    // MARK: Photographs

    var visual: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("Each photograph sheet holds the same picture twice, in two halves (top and bottom, or left and right for an upright picture). Look at it under neutral light (daylight from a window, not direct sun) and compare both halves with the photo on the screen — ideally in the full-screen view on the neutral grey. Which half is closer?"))
            let roles = PhotoRole.known.filter { role in model.data.plan.contains { $0.content.photoRole == role } }
            if roles.isEmpty {
                note(tr("No photographs in the print order."))
            }
            ForEach(roles) { role in
                visualRow(role)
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
