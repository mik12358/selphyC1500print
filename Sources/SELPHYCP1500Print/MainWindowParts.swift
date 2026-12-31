import AppKit
import SwiftUI

/// What the preview has computed for the photo on screen, shared with the inspector.
@MainActor
@Observable
final class PreviewAnalysis {
    var preview: PreviewService.Preview?
    var mode: PreviewPanel.Mode = .compare
    /// While its button is held, the preview shows the photo without its adjustments.
    var showsUnadjusted = false
}

/// The inspector of the main window (trailing column): the settings of the conversion and of the
/// print, the preview options and the analysis of the photo on screen. The same settings as in
/// the Settings window and in the Statistics window: a change anywhere shows everywhere.
struct MainInspector: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    /// Absent where the window is shown on its own, in the tests.
    @Environment(PrinterSettingsReader.self) private var printerSettings: PrinterSettingsReader?
    let analysis: PreviewAnalysis
    let openSettings: () -> Void
    /// The photo on screen's pixels per inch on the sheet, when known (PrintResolution).
    var resolution: Double? = nil
    /// The size in pixels of the photo on screen, when known.
    var photoSize: CGSize? = nil
    /// Whether the photo on screen prints with a frame: it is then always printed whole.
    var hasFrame = false
    /// Whether the photo on screen has its sheet for itself: only there is it placed with the margin.
    var isAlone = true
    /// The numbers of photos per sheet in the print (nil: the one chosen for all), whether some sheet has its own, and
    /// whether there is more than one photo to share out.
    var layouts: Set<SheetLayout>? = nil
    var hasOwnCounts = false
    var hasSeveralPhotos = false
    /// The photo on screen and the list it is in, for the adjustments.
    var photo: URL? = nil
    var photos: [URL] = []

    private var hasSheetsOfOne: Bool { (layouts ?? [settings.photosPerSheet]).contains(.one) }
    private var hasSheetsOfSeveral: Bool { (layouts ?? [settings.photosPerSheet]).contains { $0 != .one } }

    // A scroll view of plain sections rather than a grouped Form: the Form's rows are AppKit table
    // cells, rebuilt whenever a section comes and goes (the analysis appears with each preview).
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.l) {
                if let photo {
                    AdjustmentsPanel(photo: photo, photos: photos, analysis: analysis)
                        // Another photo: what was being typed is not for it.
                        .id(photo)
                }
                section(tr("Conversion")) {
                    field(tr("Rendering intent")) {
                        Picker(tr("Rendering intent"), selection: Bindable(settings).renderingIntent) {
                            ForEach(RenderingIntent.allCases) { intent in
                                Text(intent.title).tag(intent)
                            }
                        }
                    }
                    caption(settings.renderingIntent.explanation)
                    field(tr("Output file format")) {
                        Picker(tr("Output file format"), selection: Bindable(settings).outputFormat) {
                            ForEach(OutputFormat.allCases) { format in
                                Text(format.title).tag(format)
                            }
                        }
                    }
                    caption(settings.outputFormat.explanation)
                    Button(tr("Profile and more in Settings…"), action: openSettings)
                        .buttonStyle(.link)
                        .font(.callout)
                        .multilineTextAlignment(.leading)
                }
                section(tr("Printing")) {
                    field(tr("Paper on the SELPHY")) {
                        Picker(tr("Paper on the SELPHY"), selection: Bindable(settings).printsWithBorder) {
                            Text(tr("Postcard (borderless)")).tag(false)
                            Text(tr("Postcard (with border)")).tag(true)
                        }
                    }
                    caption(settings.printsWithBorder
                            ? tr("Prints on about 94 × 139 mm in the middle of the paper: the white border is about 3 mm at the sides and 4 mm above and below.")
                            : tr("Prints up to the edge of the paper (100 × 148 mm)."))
                    if let printerSettings {
                        PrinterSettingsBox(reader: printerSettings)
                    }
                    field(tr("Photos per sheet")) {
                        Picker(tr("Photos per sheet"), selection: Bindable(settings).photosPerSheet) {
                            ForEach(SheetLayout.allCases) { layout in
                                Text(layout.title).tag(layout)
                            }
                        }
                    }
                    if hasOwnCounts {
                        caption(tr("Some sheets have their own number: this one is for the others and for new sheets."))
                    } else if hasSeveralPhotos {
                        caption(tr("For all the sheets. In the Postcard layout view each sheet can have its own number."))
                    }
                    if hasSheetsOfOne {
                        field(hasSheetsOfSeveral ? tr("Image placement (sheets of 1 photo)") : tr("Image placement")) {
                            Picker(tr("Image placement"), selection: Bindable(settings).photoPlacement) {
                                ForEach(PhotoPlacement.allCases) { Text($0.title).tag($0) }
                            }
                            .disabled(hasFrame)
                        }
                        if hasFrame {
                            caption(tr("With a frame the whole photo is always printed, made smaller."))
                        } else if settings.hasPhotoMargin {
                            marginControls
                        }
                    }
                    if settings.photosPerSheet != .one {
                        field(tr("Copies")) {
                            Toggle(tr("Repeat each photo"), isOn: Bindable(settings).repeatEachPhoto)
                                .help(SheetsLayoutView.repeatHelp)
                        }
                    }
                    if hasSheetsOfSeveral {
                        field(tr("Between photos")) {
                            millimetreStepper(Bindable(settings).sheetGapBetween, range: PrintRaster.Spacing.betweenRange,
                                              label: tr("White border between the photos"))
                        }
                        field(tr("At the edge")) {
                            millimetreStepper(Bindable(settings).sheetGapEdge, range: PrintRaster.Spacing.edgeRange,
                                              label: tr("White border at the edge of the sheet"))
                                .help(Self.edgeMinimumHelp)
                        }
                        .help(Self.edgeMinimumHelp)
                        caption(settings.repeatsPhotos && hasOwnCounts
                                ? tr("Every sheet holds copies of one photo, each whole: never cropped or stretched.")
                                : settings.repeatsPhotos
                                ? trf("Every sheet holds %d copies of one photo, each whole: never cropped or stretched.", settings.photosPerSheet.rawValue)
                                : tr("Each photo is printed whole, never cropped or stretched. In the Postcard layout view you can move the photos between places and sheets."))
                    }
                    if let resolution {
                        resolutionNote(resolution)
                    }
                    Toggle(tr("I will check it with the scanner"), isOn: Bindable(settings).checksWithScanner)
                    if settings.checksWithScanner {
                        caption(tr("For the next print or sheet added to the queue: the app picks even areas on it and keeps them. At least 24 hours after printing, scan it and open Advanced > Check a Print with the Scanner."))
                    }
                }
                section(tr("Preview")) {
                    Toggle(tr("Neutral grey behind the photo"), isOn: Bindable(settings).previewNeutralSurround)
                        .help(tr("A middle grey (L* 50) around the photo in every theme: a white or black frame makes colours and brightness look different."))
                    Toggle(tr("Simulate paper white"), isOn: Bindable(settings).simulatePaperWhite)
                    Toggle(tr("Monitor black instead of printed black"), isOn: Bindable(settings).previewMonitorBlack)
                        .disabled(settings.simulatePaperWhite)
                }
                section(tr("This photo")) {
                    if let preview = analysis.preview {
                        PhotoAnalysisView(preview: preview)
                    } else {
                        caption(tr("Computing the preview…"))
                    }
                }
                caption(tr("Simulation computed from the printer profile: a prediction, not a print proof."))
            }
            .pickerStyle(.menu)
            .toggleStyle(.checkbox)
            .padding(Design.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(palette.paintsBackgrounds ? palette.windowBackground : Color.clear)
    }

    /// The white margin around the only photo of a sheet, and what comes out for the photo on screen.
    @ViewBuilder private var marginControls: some View {
        field(tr("Margin")) {
            millimetreStepper(Bindable(settings).photoMargin, range: PhotoMargin.widthRange, label: tr("White margin around the photo"))
        }
        field(tr("More below the photo")) {
            millimetreStepper(Bindable(settings).photoMarginBelow, range: PhotoMargin.extraRange,
                              label: tr("White added to the margin below the photo"))
        }
        caption(tr("Measured from the edge of the paper. The photo stays whole, so where its shape differs from the paper's two sides are wider."))
        if isAlone, let photoSize, let margin = settings.sheetSpacing.margin {
            let made = margin.result(photo: photoSize, on: settings.sheetPaper.area)
            caption(trf("This photo: %@ × %@ mm. White: %@ mm at the sides, %@ mm above, %@ mm below.",
                        millimetres(made.width), millimetres(made.height), millimetres(made.sides), millimetres(made.above), millimetres(made.below)))
        }
    }

    /// Why the border at the edge of a sheet of several photos starts at 2 mm.
    static var edgeMinimumHelp: String {
        tr("At least 2 mm: the paper can shift by about 1 mm in the printer, and on the borderless Postcard a thinner border could vanish on one side.")
    }

    /// The photo on screen's resolution on the sheet, with a warning when it prints softer.
    private func resolutionNote(_ ppi: Double) -> some View {
        let value = Int(ppi.rounded())
        return VStack(alignment: .leading, spacing: Design.xxs) {
            Label(trf("This photo on the sheet: %d pixels per inch", value),
                  systemImage: PrintResolution.isLow(ppi) ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.callout)
                .foregroundStyle(PrintResolution.isLow(ppi) ? Color.orange : Color.secondary)
            caption(PrintResolution.isLow(ppi)
                    ? tr("Enlarged more than 1.5 times on the sheet: it prints softer than the printer can (300 dots per inch).")
                    : ppi < Double(PrintRaster.dpi)
                    ? tr("Slightly enlarged on the sheet (at most 1.5 times): a little softer, usually hard to see.")
                    : tr("As sharp as the printer prints (300 dots per inch)."))
        }
    }

    /// A labelled control: the label above, the control the full width of the inspector, so that
    /// every menu lines up whatever the length of its title or language.
    private func field<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: Design.xs) {
            Text(label).font(.callout)
                .accessibilityHidden(true)
            control()
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Design.s) {
            SectionTitle(text: title)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func millimetres(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(settings.language.locale))
    }

    /// A width in millimetres, by half millimetres.
    private func millimetreStepper(_ value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        let shown = millimetres(value.wrappedValue)
        return HStack(spacing: Design.s) {
            Text(trf("%@ mm", shown))
                .monospacedDigit()
            Stepper(label, value: value, in: range, step: 0.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityValue(trf("%@ mm", shown))
    }
}

/// What the model predicts for the photo: the three views explained and the checks. Estimates
/// from the printer profile, to be confirmed with a print.
struct PhotoAnalysisView: View {
    let preview: PreviewService.Preview

    var body: some View {
        let stats = preview.stats
        VStack(alignment: .leading, spacing: Design.s) {
            Grid(alignment: .leading, horizontalSpacing: Design.m, verticalSpacing: Design.xs) {
                metric(tr("Mean deviation"), localized("%.1f", stats.meanDeltaE))
                metric(tr("95th percentile"), localized("%.1f", stats.p95DeltaE))
                metric(tr("Not reproducible (ΔE00 > 3)"), localized("%.0f%%", stats.shareNotReproducible * 100))
                metric(tr("Below the darkest tone"), localized("%.0f%%", stats.shareBelowDarkestTone * 100))
            }
            Text(trf("Shadows darker than the darkest reproduced tone (L* %.0f): %.0f%% of pixels — they are merged or compressed.", stats.darkestToneL, stats.shareBelowDarkestTone * 100))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if stats.isBlackAndWhite {
                Group {
                    if let chroma = stats.neutralP95Chroma {
                        Text(trf("Black-and-white photo: predicted residual tint in reproducible tones C* %.1f (0 = neutral).", chroma))
                    } else {
                        Text(tr("Black-and-white photo: no reproducible neutral tone to evaluate."))
                    }
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
            if preview.outOfGamutFraction > 0.005 {
                Text(trf("About %.0f%% of pixels have printable colours outside the monitor's gamut: they are clipped in the preview.", preview.outOfGamutFraction * 100))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if preview.usedSRGBFallback {
                Label(tr("Monitor profile unusable: the preview uses sRGB."), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            DisclosureGroup(tr("What the views show")) {
                VStack(alignment: .leading, spacing: Design.xs) {
                    row(tr("Original"), trf("sRGB numbers of the photo (%@).", preview.sourceDescription))
                    row(tr("Without correction"), trf("the same numbers sent to the printer, shown with the profile's model and converted to the monitor profile (%@).", preview.displayName))
                    row(tr("With correction"), tr("the numbers corrected by the profile, shown the same way. The exported file tags them sRGB."))
                }
                .padding(.top, Design.xs)
            }
            .font(.caption)
        }
    }

    @ViewBuilder
    private func metric(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.monospacedDigit().weight(.medium))
                .gridColumnAlignment(.trailing)
        }
    }

    private func row(_ title: String, _ text: String) -> some View {
        Text("\(Text(title + ": ").bold())\(text)")
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The main window before there is anything to preview: the three steps of the work, with the
/// one to do now in evidence.
struct WelcomeView: View {
    @Environment(\.palette) private var palette
    let profileName: String?
    let photoCount: Int
    let openSettings: () -> Void
    let addPhotos: () -> Void
    let drop: ([URL]) -> Bool

    @State private var isTargeted = false

    var body: some View {
        ScrollView {
            VStack(spacing: Design.xl) {
                VStack(spacing: Design.s) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .accessibilityHidden(true)
                    Text(tr("Correct colours on the Canon SELPHY CP1500"))
                        .font(.title2.weight(.semibold))
                    Text(tr("The photos are converted with your printer's profile into corrected copies, to print or to save. The originals are never changed."))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: Design.m) {
                    StepCard(number: 1,
                             title: tr("Choose the printer profile"),
                             detail: profileName.map { trf("In use: %@", $0) }
                                ?? tr("The Farbenwerk ICC profile of your printer and paper (.icc file)."),
                             state: profileName == nil ? .current : .done,
                             actionTitle: profileName == nil ? tr("Open Settings…") : nil,
                             action: openSettings)
                    StepCard(number: 2,
                             title: tr("Add the photos"),
                             detail: tr("JPEG, JPEG XL, HEIC, AVIF, WebP, PNG or TIFF: drop them here or in the list, or add them with Command-O."),
                             state: photoCount > 0 ? .done : (profileName == nil ? .later : .current),
                             actionTitle: tr("Add images…"),
                             action: addPhotos)
                    StepCard(number: 3,
                             title: tr("Generate, then print or save"),
                             detail: tr("Check the preview and the statistics, generate the corrected copies, then print them or save them to a folder."),
                             state: .later,
                             actionTitle: nil,
                             action: {})
                }
            }
            .frame(maxWidth: 560)
            .padding(Design.xxl)
            .frame(maxWidth: .infinity)
        }
        .background(palette.imageSurround.opacity(palette.paintsBackgrounds ? 1 : 0))
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: Design.largeCorner)
                    .strokeBorder(palette.highlight, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(Design.m)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in drop(urls) } isTargeted: { isTargeted = $0 }
    }
}

/// One step of the welcome screen.
private struct StepCard: View {
    enum Stage { case done, current, later }

    @Environment(\.palette) private var palette

    let number: Int
    let title: String
    let detail: String
    let state: Stage
    let actionTitle: String?
    let action: () -> Void

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: Design.m) {
                ZStack {
                    Circle()
                        .fill(state == .current ? (palette.tint ?? Color.accentColor) : Color.secondary.opacity(0.25))
                        .frame(width: 28, height: 28)
                    if state == .done {
                        Image(systemName: "checkmark").font(.callout.weight(.bold)).foregroundStyle(.white)
                    } else {
                        Text("\(number)").font(.callout.weight(.semibold).monospacedDigit())
                            .foregroundStyle(state == .current ? Color.white : Color.secondary)
                    }
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Design.xs) {
                    Text(title).font(.headline)
                        .foregroundStyle(state == .later ? .secondary : .primary)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Design.s)
                if let actionTitle, state != .later {
                    if state == .current {
                        Button(actionTitle, action: action).buttonStyle(.borderedProminent)
                    } else {
                        Button(actionTitle, action: action)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(trf("Step %d: %@", number, title))
        .accessibilityValue(state == .done ? tr("Completed") : "")
    }
}
