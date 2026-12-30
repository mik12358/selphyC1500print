import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The scanner steps of the assistant: the reference chart and the scanner check (session 1), and
/// the ColorChecker scanned again on the measuring day.
extension ValidationAssistantView {
    // MARK: Reference chart

    var reference: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("The physical ColorChecker is scanned to measure the error of the scanner chain: before printing, and again on measuring day. Its reference values depend on the chart model and on when it was made: X-Rite changed the formulation in November 2014."))
            ForEach(ColourTargetModel.allCases) { targetModel in
                GroupBox(targetModel.title) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(ReferenceSet.builtIn.filter { $0.model == targetModel }) { set in
                            referenceRow(set)
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            GroupBox(tr("Your own values")) {
                VStack(alignment: .leading, spacing: 8) {
                    if let imported = model.data.importedReference { referenceRow(imported) }
                    note(tr("A CSV file with L, a, b columns (D50), or a CGATS / IT8 file with LAB or XYZ data, in the order of the patches: 24 for a Classic, 140 for an SG."))
                    Button(tr("Import values…")) { importReference() }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    func referenceRow(_ set: ReferenceSet) -> some View {
        let selected = model.data.referenceID == set.id
        return Button {
            // The one already chosen: its measurements stay.
            guard !selected else { return }
            model.data.referenceID = set.id
            model.data.clearCheckerResults()
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)   // the choice is the button's "selected" trait
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(set.edition.capitalized(with: nil)).fontWeight(selected ? .semibold : .regular)
                        if set.id == ReferenceSet.defaultID { Text(tr("default")).font(.caption).foregroundStyle(.secondary) }
                    }
                    Text(set.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(trf("Source: %@", set.source)).font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .buttonStyle(.plain)
    }

    func importReference() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText, .text, UTType(filenameExtension: "cgats") ?? .data,
                                     UTType(filenameExtension: "it8") ?? .data, UTType(filenameExtension: "txt") ?? .data]
        panel.allowsOtherFileTypes = true
        if panel.runModal() == .OK, let url = panel.url { model.importReference(from: url) }
    }

    // MARK: Scanner check (session 1)

    var scannerCheck: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("Scan the ColorChecker with exactly the settings you will use for the prints: every automatic correction off, a 48-bit (16 bits per channel) TIFF or PNG, at 300 dpi (150 at least: more brings nothing for these prints), the output colour space embedded in the file. The scanner profile is applied once: here (recommended: your profile chosen below, the scanning software doing only its own conversion), or by the scanning software with a profile it made itself — never both."))
            scannerHelp
            GroupBox(tr("Scanner profile")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(model.data.scannerProfileName ?? tr("none: the profile embedded in the scans is used"))
                            .foregroundStyle(model.data.scannerProfileName == nil ? .secondary : .primary)
                        Spacer()
                        if model.data.scannerProfileName != nil { Button(tr("Remove")) { model.setScannerProfile(nil) } }
                        Button(tr("Choose…")) { chooseScannerProfile() }
                    }
                    if model.data.scannerProfileName != nil, let check = model.scannerProfileCheck { profileFindings(check) }
                    ScannerNotes(profile: model.data.scannerProfileName ?? "")
                    note(tr("The profile chosen here is remembered for the next sessions (Settings > Colour)."))
                }
                .padding(.vertical, 4)
            }
            note(tr("The prints are made by dye sublimation, and the scanner profile on a target with other colorants: the colours read on the prints may not be exact. Comparing one sheet with another is more reliable than the figures of a single one."))
            colorCheckerPanel(.first)
        }
        .task(id: model.data.colorCheckerScanBookmark) {
            let (scan, thumbnail) = await loadedScan(.first)
            // A scan chosen before this one may be read later: the corners would go on the wrong picture.
            guard !Task.isCancelled else { return }
            colorCheckerScan = scan
            colorCheckerThumbnail = thumbnail
        }
        .task(id: model.data.scannerProfileBookmark) { await model.inspectScannerProfile() }
    }

    @ViewBuilder
    func profileFindings(_ check: ScannerProfileCheck) -> some View {
        if let fit = check.selfFit {
            if check.isSuspicious {
                Label(trf("The profile does not reproduce the patches it was made from (ΔE00 mean %.1f): it cannot measure the prints. Make it again (with ArgyllCMS: colprof -as, shaper and matrix).", fit.mean),
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                Label(trf("The profile reproduces the %d patches it was made from within %.1f ΔE00 on average.", fit.n, fit.mean),
                      systemImage: "checkmark.circle").foregroundStyle(.green)
            }
        }
        if check.identityCurves {
            note(tr("The profile has linear tone curves (a matrix only): it is right only for linear scan data, and scans saved as ordinary TIFF or PNG files are gamma-encoded."))
        }
    }

    /// One of the two ColorChecker scans: choose the file, place the corners, measure.
    @ViewBuilder
    func colorCheckerPanel(_ slot: ColorCheckerSlot) -> some View {
        let scan = slot == .first ? colorCheckerScan : againScan
        let thumbnail = slot == .first ? colorCheckerThumbnail : againThumbnail
        let corners = model.data.corners(slot)
        GroupBox(trf("ColorChecker scan (%@)", model.data.reference.title)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(model.data.checkerScanName(slot) ?? tr("no scan chosen"))
                        .foregroundStyle(model.data.checkerScanName(slot) == nil ? .secondary : .primary)
                    Spacer()
                    Button(tr("Choose…")) { chooseColorCheckerScan(slot) }
                }
                if let thumbnail, let scan {
                    let target = model.data.reference.model
                    note(corners.count < 4
                         ? trf("Click the centre of: %@. %@", target.cornerPatches[corners.count], target.orientationHint)
                         : tr("The grid shows where each patch is sampled. Check it, then measure."))
                    CornerPicker(image: thumbnail, scanSize: CGSize(width: scan.width, height: scan.height),
                                 corners: Binding(get: { model.data.corners(slot) }, set: { model.data.setCorners($0, slot) }),
                                 model: target)
                        .frame(height: 420)
                    HStack {
                        Button(tr("Clear the points")) { model.data.setCorners([], slot) }
                            .disabled(corners.isEmpty)
                        Button(tr("Measure")) { Task { await model.runScannerCheck(scan: scan, slot: slot) } }
                            .disabled(corners.count < 4 || model.busy != nil)
                            .keyboardShortcut(.return, modifiers: [.command])
                    }
                }
                if let check = model.data.check(slot) { scannerCheckResult(check) }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    func scannerCheckResult(_ check: ScannerCheckResult) -> some View {
        let names = model.data.reference.patches.map(\.name)
        VStack(alignment: .leading, spacing: 6) {
            Text(trf("ΔE00 mean %.2f · median %.2f · 95th pct %.2f · max %.2f", check.summary.mean, check.summary.median,
                        check.summary.p95, check.summary.max))
                .font(.body.monospacedDigit())
            Text(trf("Profile used: %@. Reference: %@.", ScannerCheckResult.profileTitle(check.profileUsed), check.referenceTitle)).font(.caption).foregroundStyle(.secondary)
            if check.isTrustworthy {
                Label(trf("Normal for a flatbed: differences between prints smaller than about %.1f ΔE00 will not be interpreted.", check.resolution),
                      systemImage: "checkmark.circle").foregroundStyle(.green)
            } else {
                Label(tr("Too large for a flatbed: the scanner profile is probably applied twice or not at all, the chart edition may be wrong, or an automatic correction is on."),
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if let other = check.alternativeProfile, let mean = check.alternativeMean {
                note(trf("With the %@ instead, the mean would be %.2f ΔE00.", ScannerCheckResult.profileTitle(other), mean)
                     + (mean + 2 < check.summary.mean ? " " + tr("That is much lower: the scan was probably already converted, so do not apply the scanner profile again.") : ""))
            }
            let worst = check.de00.enumerated().sorted { $0.element > $1.element }.prefix(3)
            Text(trf("Worst patches: %@", worst.map { "\(names.indices.contains($0.offset) ? names[$0.offset] : "\($0.offset + 1)") (\(localized("%.1f", $0.element)))" }.joined(separator: ", ")))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(check.diagnosis(patchNames: names).enumerated()), id: \.offset) { _, finding in
                Label(finding.text, systemImage: finding.isProblem ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(finding.isProblem ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup(tr("Every patch")) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
                    GridRow {
                        Text(tr("Patch")).bold()
                        Text(tr("Measured L* a* b*")).bold()
                        Text(tr("Reference L* a* b*")).bold()
                        Text("ΔE00").bold()
                    }
                    ForEach(check.de00.indices, id: \.self) { i in
                        GridRow {
                            Text(names.indices.contains(i) ? names[i] : "\(i + 1)")
                            Text(Self.labText(check.measuredLab[i]))
                            Text(Self.labText(check.referenceLab[i]))
                            Text(localized("%.1f", check.de00[i]))
                        }
                    }
                }
                .font(.caption.monospacedDigit())
                .padding(.top, 4)
            }
        }
    }

    static func labText(_ lab: [Double]) -> String {
        lab.count == 3 ? localized("%5.1f %+6.1f %+6.1f", lab[0], lab[1], lab[2]) : ""
    }

    var scannerHelp: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { showingScannerHelp.toggle() } label: {
                Label(tr("How to set up the scanning software"), systemImage: showingScannerHelp ? "chevron.down" : "chevron.right")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            if showingScannerHelp { scannerHelpText }
        }
    }

    var scannerHelpText: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("VueScan 9.8")).font(.headline)
                note(tr("Input: Media Color, Bits per pixel 48 bit, Scan resolution 300 dpi, Auto skew off, Rotation None."))
                note(tr("Filter: every filter off (Infrared clean, Restore colors, Restore fading, Grain reduction, Sharpen)."))
                note(tr("Color: Color balance None; Curve low 0.25 and Curve high 0.75 (the defaults); Brightness and Brightness red, green, blue 1; Saturation as it was when the scanner was profiled; Scanner color space Built-in; Output color space ProPhoto RGB."))
                note(tr("Output: TIFF (or PNG) file type 48 bit RGB, TIFF profile (or PNG profile) on, so that the output colour space is embedded; compression Off or Standard, both lossless."))
                Text(tr("The scanner profile, with ArgyllCMS")).font(.headline)
                note(tr("Scan the ColorChecker (or an IT8 target) with the settings above, then build the profile from that scan, giving the full path of ArgyllCMS's ref folder (with Homebrew: /opt/homebrew/share/argyll/ref):"))
                Text("scanin -v -dipn scan.tif REF/ColorChecker.cht REF/ColorChecker.cie\ncolprof -v -D \"Scanner\" -qm -as scan")
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .padding(8)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                note(tr("Open diag.tif to check that every patch was found, then choose scan.icc as the scanner profile. Use -as (curves and matrix): a matrix-only profile cannot follow the tone curve of a TIFF and misses the colours by several ΔE00. With an IT8 target use it8.cht and the reference file of its batch: the ColorChecker check is then independent of the profile."))
                Text(tr("Other scanning software")).font(.headline)
                note(tr("The same principle: every automatic correction off, 16 bits per channel, the output colour space embedded, the scanner profile applied once (by the scanning software or here, never both), and the same settings for the ColorChecker and for the prints."))
            }
            .padding(.top, 8)
            .padding(.leading, 20)
    }

    func chooseScannerProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "icc") ?? .data, UTType(filenameExtension: "icm") ?? .data]
        if panel.runModal() == .OK, let url = panel.url { model.setScannerProfile(url) }
    }

    func chooseColorCheckerScan(_ slot: ColorCheckerSlot) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.scanTypes
        if panel.runModal() == .OK, let url = panel.url { model.setColorCheckerScan(url, slot: slot) }
    }

    /// Scans are 16-bit TIFF or PNG files.
    static let scanTypes: [UTType] = [.tiff, .png]

    // MARK: ColorChecker again (session 3)

    var scannerAgain: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("Before scanning the prints, scan the ColorChecker again with the settings you will use for them. Compared with the scan of the scanner check, it shows whether a setting of the scanning software, or the scanner itself, has changed since."))
            restNotice
            ScannerNotes(profile: model.data.scannerProfileName ?? "")
            if model.data.scannerCheck == nil {
                note(tr("Do the scanner check first: this scan is compared with it."))
            }
            colorCheckerPanel(.again)
            if let comparison = model.data.recheckComparison { recheckResult(comparison) }
        }
        .task(id: model.data.againScanBookmark) {
            let (scan, thumbnail) = await loadedScan(.again)
            guard !Task.isCancelled else { return }
            againScan = scan
            againThumbnail = thumbnail
        }
    }

    /// The scan of a ColorChecker and its reduced copy for the screen, both made off the main thread.
    private func loadedScan(_ slot: ColorCheckerSlot) async -> (ScanImage?, CGImage?) {
        guard let scan = await model.loadColorCheckerScan(slot: slot) else { return (nil, nil) }
        let thumbnail = await Task.detached(priority: .userInitiated) { scan.thumbnail(maxDimension: 1400) }.value
        return (scan, thumbnail)
    }

    @ViewBuilder
    func recheckResult(_ comparison: RecheckComparison) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if comparison.isSame {
                Label(trf("Same as the scanner check: the two scans differ by %.2f ΔE00 on average. Scan the prints with these settings.", comparison.difference.mean),
                      systemImage: "checkmark.circle").foregroundStyle(.green)
            } else {
                Label(trf("The two scans differ by %.2f ΔE00 on average (max %.2f): a setting of the scanning software or the scanner has changed since the scanner check. Compare the settings with the help in the scanner check before scanning the prints.", comparison.difference.mean, comparison.difference.max),
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                ForEach(comparison.fileDifferences, id: \.self) { note(trf("This scan: %@.", $0)) }
                if !comparison.sameProfile { note(tr("The two checks did not use the same profile.")) }
            }
        }
    }
}
