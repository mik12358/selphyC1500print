import SwiftUI
import AppKit

/// Soft-proof preview of the selected photo: original, expected print without correction and
/// expected print with correction, a before/after slider and analysis overlays (deviation map
/// with an adjustable scale, shadows the printer cannot reproduce, colours outside its gamut,
/// Postcard layout). A model-based simulation from the printer profile, not a print proof.
struct PreviewPanel: View {
    @Environment(AppSettings.self) private var settings
    let photo: URL?
    let hasPhotos: Bool
    /// Shared with the inspector, which shows the analysis of the photo on screen.
    var analysis: PreviewAnalysis? = nil
    /// The sheets of the print: the arrangement shown (and changed) in the Postcard layout view.
    var sheets: Sheets? = nil
    /// Changes when the corrected copies have been generated: the preview then shows the Postcard layout.
    var showLayout: Int = 0
    /// With *Fill the paper*, where the crop of the photo on screen lies (dragged in the Postcard layout).
    var cropPosition: Binding<CropPosition>? = nil

    struct Sheets {
        let arrangement: SheetArrangement
        let photos: [URL]
        let change: (SheetArrangement) -> Void
        let select: (URL) -> Void
        /// Another number of photos for one sheet.
        var setCount: (SheetLayout, Int) -> Void = { _, _ in }
        var cropPosition: (URL) -> CropPosition = { _ in .centre }
        /// The sizes of the photos in pixels, as far as they are known: panoramic ones have places of their own.
        var sizes: [URL: CGSize] = [:]
    }

    enum Mode: String, CaseIterable, Identifiable {
        case original, uncorrected, corrected, reveal, compare, heatMap, shadows, gamut, layout

        var id: String { rawValue }

        var title: String {
            switch self {
            case .original: tr("Original")
            case .uncorrected: tr("Without correction")
            case .corrected: tr("With correction")
            case .reveal: tr("Correction by ΔE")
            case .compare: tr("Compare")
            case .heatMap: tr("ΔE map")
            case .shadows: tr("Dark zones")
            case .gamut: tr("Out of gamut")
            case .layout: tr("Postcard layout")
            }
        }
    }

    enum Zoom: String, CaseIterable, Identifiable {
        case fit, x100, x200, x400

        var id: String { rawValue }

        var title: String {
            switch self {
            case .fit: tr("Fit")
            case .x100: "100%"
            case .x200: "200%"
            case .x400: "400%"
            }
        }

        /// Points per preview pixel; nil = fit the area.
        var factor: Double? {
            switch self {
            case .fit: nil
            case .x100: 1
            case .x200: 2
            case .x400: 4
            }
        }
    }

    @State private var mode: Mode = .compare
    /// All the sheets in the Postcard layout, or only that of the photo on screen; nil: not chosen (see `showsAllSheets`).
    @State private var allSheets: Bool?
    @State private var zoom: Zoom = .fit
    @State private var preview: PreviewService.Preview?
    @State private var errorMessage: String?
    @State private var isRendering = false
    @State private var sliderFraction = 0.5
    @State private var deltaEScale = DeltaEScale.standard
    @State private var shadowMargin = 0.0
    @State private var gamutLoss = 8.0
    /// *Correction by ΔE*: pixels whose ΔE00 is above this show the corrected print. Starts at the
    /// photo's largest ΔE00 (`revealStart`, all original) with every new preview.
    @State private var revealThreshold = 0.0
    @State private var revealStart = 0.0
    @State private var overlay: CGImage?
    /// Share of highlighted pixels in the Dark zones / Out of gamut views, computed with the overlay.
    @State private var overlayShare: Double?
    @State private var generation = 0
    /// The pointer readout lives in its own object, held without observing it: pointer moves then
    /// redraw only the readout line, not the whole panel (images, overlays, controls).
    @State private var pointer = PointerReadout()
    /// The images while the photo's adjustments change (2.3), until the preview above catches up.
    @State private var live = LivePreview()
    /// What `preview` was made of.
    @State private var rendered: RenderKey?
    /// Keeps the decoded/corrected buffers and renderings between re-renders; shared with the
    /// full-screen view, which shows the same reduced preview at once while it computes the full size.
    private var session: PreviewSession { .shared }

    /// Everything that changes the result; used to re-render automatically.
    private struct RenderKey: Equatable {
        var photo: URL?
        var intent: RenderingIntent
        var bpc: Bool
        var paper: Bool
        var previewBPC: Bool
        var profile: Data?
        var adjustments: PhotoAdjustments

        /// Whether nothing but the adjustments changed.
        func differsOnlyInAdjustments(from other: RenderKey) -> Bool {
            var same = other
            same.adjustments = adjustments
            return self == same && self != other
        }
    }

    /// Everything that changes the overlay image.
    private struct OverlayKey: Equatable {
        var mode: Mode
        var scale: DeltaEScale
        var margin: Double
        var gamutLoss: Double
        var revealThreshold: Double
        var generation: Int
    }

    private var currentPhoto: URL? { photo }

    private var renderKey: RenderKey {
        RenderKey(
            photo: currentPhoto,
            intent: settings.renderingIntent,
            bpc: settings.blackPointCompensation,
            paper: settings.simulatePaperWhite,
            previewBPC: settings.previewMonitorBlack,
            profile: settings.profileBookmark,
            adjustments: PhotoEdits.shared.adjustments(of: currentPhoto)
        )
    }

    /// What to show in place of the preview: the photo with the values the sliders have now, or without its adjustments
    /// while the button for it is held. nil: the preview already is what is wanted.
    private var liveRequest: LivePreview.Request? {
        let key = renderKey
        guard let photo, let rendered, key == rendered || key.differsOnlyInAdjustments(from: rendered) else { return nil }
        let wanted = analysis?.showsUnadjusted == true ? .none : key.adjustments
        guard wanted != rendered.adjustments else { return nil }
        var options = previewOptions
        options.adjustments = wanted
        let request = LivePreview.Request(photo: photo, options: options, uncorrected: mode == .uncorrected || mode == .compare,
                                          corrected: [.corrected, .compare, .reveal, .layout].contains(mode))
        return request.uncorrected || request.corrected ? request : nil
    }

    private var previewOptions: PreviewService.Options {
        var options = PreviewService.Options(
            intent: settings.renderingIntent,
            blackPointCompensation: settings.blackPointCompensation
        )
        options.simulatePaperWhite = settings.simulatePaperWhite
        options.previewBlackPointCompensation = settings.previewMonitorBlack
        options.adjustments = PhotoEdits.shared.adjustments(of: currentPhoto)
        return options
    }

    private func corrected(_ preview: PreviewService.Preview) -> CGImage { live.shown?.images.corrected ?? preview.corrected }
    private func uncorrected(_ preview: PreviewService.Preview) -> CGImage { live.shown?.images.uncorrected ?? preview.uncorrected }

    private var overlayKey: OverlayKey {
        OverlayKey(mode: mode, scale: deltaEScale, margin: shadowMargin, gamutLoss: gamutLoss,
                   revealThreshold: revealThreshold, generation: generation)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !hasPhotos {
                placeholder(tr("Add a photo to see the preview."), symbol: "photo.on.rectangle.angled")
            } else if !settings.hasProfile {
                placeholder(tr("Choose the ICC profile to see the preview."), symbol: "doc.badge.gearshape")
            } else {
                controls
                previewArea
                canvasFooter
            }
        }
        .task(id: renderKey) { await render() }
        .onChange(of: liveRequest) { _, request in live.show(request) }
        .onChange(of: overlayKey) { recomputeOverlay() }
        .onChange(of: photo) {
            pointer.reading = nil
            analysis?.showsUnadjusted = false
        }
        .onChange(of: mode, initial: true) { analysis?.mode = mode }
        .onChange(of: showLayout) { mode = .layout }
    }

    /// Under the image: the colour under the pointer, and how to read the view on screen.
    private var canvasFooter: some View {
        VStack(alignment: .leading, spacing: Design.xxs) {
            readout
            if mode == .compare {
                Text(tr("Left: predicted print without correction. Right: with correction. Drag to move the divider."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if mode == .reveal {
                Text(isAdjusted ? Self.revealHintAdjusted : Self.revealHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let preview, preview.usedSRGBFallback {
                Label(tr("Monitor profile unusable: the preview uses sRGB."), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    /// The photo the print is compared with is not the file as it is.
    private var isAdjusted: Bool { rendered.map { !$0.adjustments.isNone } ?? false }

    static var revealHintAdjusted: String {
        tr("The photo as adjusted, with the predicted print with correction in place of the pixels whose ΔE00 is above the slider: lower it to see where the print departs most, worst first.")
    }

    static var revealHint: String {
        tr("The original photo, with the predicted print with correction in place of the pixels whose ΔE00 is above the slider: lower it to see where the print departs most, worst first.")
    }

    private func placeholder(_ text: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(text)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Picker(tr("View"), selection: $mode) {
                    ForEach(Mode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                // May get narrower (the menu truncates its title): the zoom control cannot, and
                // the window's columns keep their widths in every language.
                .frame(minWidth: 120, idealWidth: 200, maxWidth: 220)
                .layoutPriority(-1)
                Picker(tr("Zoom"), selection: $zoom) {
                    ForEach(Zoom.allCases) { zoom in
                        Text(zoom.title).tag(zoom)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(mode == .layout)
                .help(tr("Zoom of the preview image (100% = one preview pixel per point). Scroll to move around."))
                Spacer()
                if isRendering {
                    ProgressView().controlSize(.small)
                        .help(tr("Computing the preview…"))
                }
            }
            modeControls
        }
    }

    @ViewBuilder
    private var modeControls: some View {
        switch mode {
        case .heatMap:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(tr("ΔE scale: from")).font(.caption)
                    Slider(value: Binding(
                        get: { Double(deltaEScale.low) },
                        set: { deltaEScale.low = Float($0); deltaEScale = deltaEScale.clamped() }
                    ), in: 0...20, step: 0.5)
                    .frame(maxWidth: 180)
                    Text(localized("%.1f", deltaEScale.low)).font(.caption.monospacedDigit())
                    Text(tr("to")).font(.caption)
                    Slider(value: Binding(
                        get: { Double(deltaEScale.high) },
                        set: { deltaEScale.high = Float($0); deltaEScale = deltaEScale.clamped() }
                    ), in: 1...30, step: 0.5)
                    .frame(maxWidth: 180)
                    Text(localized("%.1f", deltaEScale.high)).font(.caption.monospacedDigit())
                    Button(tr("Reset")) { deltaEScale = .standard }
                        .controlSize(.small)
                        .disabled(deltaEScale == .standard)
                }
                HStack(spacing: 8) {
                    Text(localized("%.1f", deltaEScale.low)).font(.caption2.monospacedDigit())
                    HeatLegend(scale: deltaEScale)
                        .frame(width: 200, height: 10)
                    Text(localized("%.1f", deltaEScale.high)).font(.caption2.monospacedDigit())
                    Text(tr("ΔE00: transparent below the first value, red from the second."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .shadows:
            if let preview {
                let darkest = preview.stats.darkestToneL
                let share = overlayShare ?? 0
                HStack(spacing: 10) {
                    Text(tr("Margin above the darkest tone")).font(.caption)
                    Slider(value: $shadowMargin, in: 0...15, step: 0.5)
                        .frame(maxWidth: 180)
                    Text(localized("%.1f L*", shadowMargin)).font(.caption.monospacedDigit())
                    Text(trf("Highlighted: darker than L* %.0f, the darkest tone the printer reproduces: %.0f%% of pixels.", darkest + shadowMargin, share * 100))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .gamut:
            if preview != nil {
                let share = overlayShare ?? 0
                HStack(spacing: 10) {
                    Text(tr("Chroma lost above")).font(.caption)
                    Slider(value: $gamutLoss, in: 2...30, step: 1)
                        .frame(maxWidth: 180)
                    Text(localized("C* %.0f", gamutLoss)).font(.caption.monospacedDigit())
                    Text(trf("Highlighted: colours the print makes duller by more than this: %.0f%% of pixels.", share * 100))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .reveal:
            if preview != nil {
                let share = overlayShare ?? 0
                HStack(spacing: 10) {
                    Text(tr("Corrected above ΔE00")).font(.caption)
                    Slider(value: $revealThreshold, in: 0...max(0.1, revealStart), step: 0.1)
                        .frame(maxWidth: 220)
                        .accessibilityLabel(tr("Corrected above ΔE00"))
                    Text(localized("%.1f", revealThreshold)).font(.caption.monospacedDigit())
                    Button(tr("Reset")) { revealThreshold = revealStart }
                        .controlSize(.small)
                        .disabled(revealThreshold == revealStart)
                        .help(tr("Back to the photo's largest ΔE00: the whole photo before the correction."))
                    Text(trf("Corrected: %.1f%% of pixels; the largest ΔE00 of this photo is %.1f.", share * 100, revealStart))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .layout where showsAllSheets:
            VStack(alignment: .leading, spacing: 8) {
            sheetsSwitch
            HStack(spacing: 10) {
                // Numbers only: four titles side by side would not leave room for the text.
                Text(tr("Photos per sheet")).fixedSize()
                Picker(tr("Photos per sheet"), selection: Bindable(settings).photosPerSheet) {
                    ForEach(SheetLayout.allCases) { Text(String($0.rawValue)).accessibilityLabel($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if settings.photosPerSheet != .one {
                    Toggle(tr("Repeat each photo"), isOn: Bindable(settings).repeatEachPhoto)
                        .help(SheetsLayoutView.repeatHelp)
                        .fixedSize()
                }
                Text(tr("Every sheet as it will print. A sheet can have its own number of photos: choose it under the sheet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            FrameControls(photo: photo, onSheets: true)
            }
        case .layout:
            VStack(alignment: .leading, spacing: 8) {
            sheetsSwitch
            HStack(spacing: 10) {
                Picker(tr("Image placement"), selection: Bindable(settings).photoPlacement) {
                    ForEach(PhotoPlacement.allCases) { Text($0.title).tag($0) }
                }
                // A menu: three titles side by side would not leave room for the text.
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .disabled(photoStyle != .plain)
                Text(photoStyle != .plain
                     ? tr("With a frame the whole photo is always printed, made smaller.")
                     : settings.hasPhotoMargin
                     ? tr("The whole photo with a white margin: its width is in the panel on the right.")
                     : settings.printFit == .fill
                     ? tr("Drag the photo to choose which part stays on the sheet; the dimmed part is cut off.")
                     : tr("The whole photo is printed; the rest of the paper stays white."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if photoStyle == .plain, settings.printFit == .fill, let cropPosition, cropPosition.wrappedValue != .centre {
                    Button(tr("Centre")) { cropPosition.wrappedValue = .centre }
                        .help(tr("Put the crop back in the middle of the photo."))
                }
            }
            FrameControls(photo: photo)
            }
        default:
            EmptyView()
        }
    }

    // MARK: Image area

    @ViewBuilder
    private var previewArea: some View {
        ZStack {
            if let preview {
                if mode == .layout {
                    if showsAllSheets, let sheets {
                        SheetsLayoutView(arrangement: sheets.arrangement, listPhotos: sheets.photos,
                                         current: photo, onChange: sheets.change,
                                         // A click on a sheet of one photo must not close the view of all of them.
                                         select: { allSheets = true; sheets.select($0) },
                                         spacing: settings.sheetSpacing, fit: settings.printFit, cropPosition: sheets.cropPosition, paper: settings.sheetPaper, decoration: commonDecoration,
                                         setFrame: { style, photo in PhotoFrames.shared.set(style, for: photo, common: settings.sheetStyle) },
                                         repeating: settings.repeatsPhotos, setCount: sheets.setCount, sizes: sheets.sizes)
                    } else if photoStyle != .plain {
                        DecoratedSheetPreview(image: corrected(preview), photo: photo, layout: singleLayout)
                            .dropDestination(for: String.self) { items, _ in dropFrame(items) }
                            .modifier(OwnFrameMarks(photo: photo))
                    } else {
                        PostcardLayoutView(image: corrected(preview), fit: settings.printFit, layout: singleLayout,
                                           position: cropPosition, spacing: settings.sheetSpacing, paper: settings.sheetPaper)
                            .dropDestination(for: String.self) { items, _ in dropFrame(items) }
                            .modifier(OwnFrameMarks(photo: photo))
                    }
                } else {
                    ZoomContainer(
                        imageSize: CGSize(width: preview.original.width, height: preview.original.height),
                        factor: zoom.factor,
                        onHover: { point in updateReading(point, preview: preview) }
                    ) {
                        ZStack {
                            imageContent(for: preview)
                            // The colours selected in the Statistics window's gamut plots (the rest dimmed).
                            GamutMaskOverlay(
                                photo: photo,
                                aspect: CGFloat(preview.original.width) / CGFloat(max(1, preview.original.height)),
                                onPreview: true
                            )
                            // The strip under the pointer in the Statistics window's ΔE distribution.
                            ScopeMarkerOverlay(
                                photo: photo,
                                aspect: CGFloat(preview.original.width) / CGFloat(max(1, preview.original.height))
                            )
                        }
                    }
                }
            } else if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            if mode != .layout { GamutSelectionBadge(photo: photo) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Design.corner))
        // Behind the photo: the middle grey (L* 50) in every theme, unless switched off; then the
        // theme's own colour.
        .background(surround)
    }

    /// Whether the photo on screen has its sheet for itself: it can then be shown large, alone.
    private var isAlone: Bool {
        guard let sheets else { return settings.photosPerSheet == .one }
        return (photo.flatMap { sheets.arrangement.layoutByPhoto[$0] } ?? settings.photosPerSheet) == .one
    }

    /// Whether the Postcard layout shows all the sheets, or that of the photo on screen: as the user chose, else all of
    /// them as soon as one has several photos.
    private var showsAllSheets: Bool {
        guard let sheets else { return false }
        return Self.showsAllSheets(sheets.arrangement, isAlone: isAlone, chosen: allSheets)
    }

    /// `chosen` counts only where the user can choose: the only photo left goes back to its own sheet, where its crop is moved.
    static func showsAllSheets(_ arrangement: SheetArrangement, isAlone: Bool, chosen: Bool?) -> Bool {
        if !isAlone { return true }
        guard hasSheetsToChoose(arrangement) else { return false }
        return chosen ?? (arrangement.hasOwnCounts || arrangement.layouts.contains { $0 != .one })
    }

    private static func hasSheetsToChoose(_ arrangement: SheetArrangement) -> Bool {
        arrangement.distinctPhotos.count > 1 || arrangement.hasOwnCounts
    }

    /// The layout of the one sheet shown.
    private var singleLayout: SheetLayout { isAlone ? .one : settings.photosPerSheet }

    /// This sheet or all of them, where there is a choice.
    @ViewBuilder private var sheetsSwitch: some View {
        if isAlone, let sheets, Self.hasSheetsToChoose(sheets.arrangement) {
            Picker(tr("Sheets shown"), selection: Binding(get: { showsAllSheets }, set: { allSheets = $0 })) {
                Text(tr("This sheet")).tag(false)
                Text(tr("All the sheets")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(tr("All the sheets: to give each its own number of photos."))
        }
    }

    /// The frame of the photo on screen: its own, or the one of all photos.
    private var photoStyle: SheetStyle { PhotoFrames.shared.style(for: photo, default: settings.sheetStyle) }

    /// What every sheet shares: the frame of all photos, the calendar, the language, the border.
    private var commonDecoration: SheetDecoration {
        SheetDecoration(style: settings.sheetStyle, calendarYear: settings.calendarYear, calendarMonth: settings.calendarMonth,
                        greetingYear: Calendar(identifier: .gregorian).component(.year, from: Date()), language: settings.language,
                        spacing: settings.sheetSpacing)
    }

    /// A frame dropped on the sheet of one photo: the same as a click on it.
    private func dropFrame(_ items: [String]) -> Bool {
        guard let style = items.first.flatMap(FrameDrag.style(from:)) else { return false }
        PhotoFrames.shared.clearAll()
        settings.sheetStyle = style
        return true
    }

    private var surround: Color {
        settings.previewNeutralSurround ? ThemePalette.middleGrey : settings.theme.palette.imageSurround
    }

    @ViewBuilder
    private func imageContent(for preview: PreviewService.Preview) -> some View {
        switch mode {
        case .original:
            ImageFit(image: preview.original)
        case .uncorrected:
            ImageFit(image: uncorrected(preview))
        case .corrected, .layout:
            ImageFit(image: corrected(preview))
        case .reveal:
            // The mask comes from the reduced analysis maps, stretched over the image: soft edges.
            ZStack {
                ImageFit(image: preview.adjusted)
                if let overlay {
                    ImageFit(image: corrected(preview))
                        .mask { ImageFit(image: overlay) }
                }
            }
        case .heatMap, .shadows, .gamut:
            ZStack {
                ImageFit(image: preview.adjusted).opacity(mode == .heatMap ? 0.45 : 0.6)
                if let overlay {
                    ImageFit(image: overlay)
                }
            }
        case .compare:
            ComparisonSlider(
                before: uncorrected(preview),
                after: corrected(preview),
                fraction: $sliderFraction
            )
        }
    }

    private func updateReading(_ point: CGPoint?, preview: PreviewService.Preview) {
        let next = point.flatMap { PreviewGeometry.reading(maps: preview.maps, u: Double($0.x), v: Double($0.y)) }
        if next != pointer.reading { pointer.reading = next }
    }

    private var readout: some View { ReadoutLine(pointer: pointer, isAdjusted: isAdjusted) }

    private func recomputeOverlay() {
        guard let preview else { overlay = nil; overlayShare = nil; return }
        switch mode {
        case .heatMap:
            overlay = Overlays.heatMap(preview.maps, scale: deltaEScale)
            overlayShare = nil
        case .shadows:
            let shadows = Overlays.shadows(preview.maps, darkestL: preview.stats.darkestToneL, margin: shadowMargin)
            overlay = shadows.mask
            overlayShare = shadows.share
        case .gamut:
            let gamut = Overlays.gamut(preview.maps, minimumLoss: Float(gamutLoss))
            overlay = gamut.mask
            overlayShare = gamut.share
        case .reveal:
            let reveal = Overlays.reveal(preview.maps, above: revealThreshold)
            overlay = reveal.mask
            overlayShare = reveal.share
        default:
            overlay = nil
            overlayShare = nil
        }
    }

    @MainActor
    private func render() async {
        guard let photo = currentPhoto, settings.hasProfile else {
            preview = nil
            rendered = nil
            analysis?.preview = nil
            isRendering = false   // left on by a render this one replaced
            return
        }
        let key = renderKey
        // While a slider moves only the image follows it (see `liveRequest`); the checks and the maps wait for it to stop.
        let onlyAdjusted = rendered.map { key.differsOnlyInAdjustments(from: $0) } ?? false
        let isSame = rendered == key
        if onlyAdjusted {
            isRendering = false
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
        }
        isRendering = true
        // A render replaced by a newer one leaves the sign on: it belongs to the newer one.
        defer { if !Task.isCancelled { isRendering = false } }
        do {
            guard let printerICC = try settings.readProfile() else { return }
            let display = PreviewService.Display.current()
            let session = session, chosen = previewOptions
            // Going quickly through the list, the previews of the photos left behind stop at their next stage.
            let result = try await Background.run(priority: .userInitiated) { stop in
                Result { try session.makePreview(sourceURL: photo, printerICC: printerICC, display: display, options: chosen,
                                                 isCancelled: { stop.isRaised }) }
            }.get()
            if Task.isCancelled { return }
            preview = result
            rendered = key
            live.source = LivePreview.Source(printerICC: printerICC, display: display)
            live.show(liveRequest)
            analysis?.preview = result
            // The threshold chosen stays while the same photo is adjusted, also when a slider comes back to where it was.
            let start = Overlays.revealStart(result.maps)
            revealThreshold = (onlyAdjusted || isSame) && revealThreshold < revealStart ? min(revealThreshold, start) : start
            revealStart = start
            generation += 1
            errorMessage = nil
        } catch {
            if Task.isCancelled { return }
            preview = nil
            rendered = nil
            analysis?.preview = nil
            overlay = nil
            overlayShare = nil
            errorMessage = trf("Preview unavailable: %@", error.localizedDescription)
        }
    }
}

/// The predicted print while the adjustments of a photo change: one image at a time, each finished before the next is started
/// with the values of that moment. (Starting again at every step of a slider, none would be finished until it stops.)
@MainActor
@Observable
final class LivePreview {
    struct Request: Equatable, Sendable {
        var photo: URL
        var options: PreviewService.Options
        var uncorrected: Bool
        var corrected: Bool
    }

    /// The printer profile and the display of the last full preview.
    struct Source: Sendable {
        var printerICC: Data
        var display: PreviewService.Display?
    }

    struct Shown {
        var request: Request
        var images: PreviewSession.LiveImages
    }

    /// The images in place of those of the full preview (nil: that one is right).
    private(set) var shown: Shown?
    /// How many images were made (tests).
    @ObservationIgnored private(set) var made = 0
    @ObservationIgnored var source: Source?
    @ObservationIgnored private var wanted: Request?
    @ObservationIgnored private var isWorking = false
    @ObservationIgnored private let session: PreviewSession

    init(session: PreviewSession = .shared) { self.session = session }

    func show(_ request: Request?) {
        wanted = request
        guard request != nil else {
            if shown != nil { shown = nil }
            return
        }
        guard !isWorking else { return }
        isWorking = true
        Task {
            while let next = wanted, next != shown?.request, let source {
                let session = session
                let images = await Task.detached(priority: .userInitiated) {
                    try? session.liveImages(sourceURL: next.photo, printerICC: source.printerICC, display: source.display, options: next.options,
                                            uncorrected: next.uncorrected, corrected: next.corrected)
                }.value
                if let images {
                    made += 1
                    // Of another photo, or no longer needed: not shown.
                    if wanted?.photo == next.photo { shown = Shown(request: next, images: images) }
                } else if wanted == next {
                    break   // the full preview says what is wrong
                }
            }
            isWorking = false
        }
    }
}

/// Scrollable, zoomable area. The content has the image's aspect ratio; `onHover` receives the
/// pointer position as fractions (0...1) of the image, or nil when it leaves.
private struct ZoomContainer<Content: View>: View {
    let imageSize: CGSize
    let factor: Double?
    let onHover: (CGPoint?) -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            let side = PreviewGeometry.contentSize(imageSize: imageSize, available: geometry.size, factor: factor)
            ScrollView([.horizontal, .vertical]) {
                content()
                    .frame(width: side.width, height: side.height)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            onHover(CGPoint(x: point.x / max(1, side.width), y: point.y / max(1, side.height)))
                        case .ended:
                            onHover(nil)
                        }
                    }
                    .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
            }
        }
    }
}

/// The Postcard sheet with the image placed as the print dialog would place it; with several
/// photos per sheet, the photo on screen in the first place and the places of the next photos
/// of the list, at the sizes the print uses (PrintRaster.cells).
struct PostcardLayoutView: View {
    let image: CGImage
    let fit: PrintFit
    var layout: SheetLayout = .one
    /// With `.fill` and one photo per sheet: where the crop lies; the photo can be dragged to move it.
    var position: Binding<CropPosition>? = nil
    /// The white border of a sheet of several photos, or the margin around one.
    var spacing: PrintRaster.Spacing = .standard
    /// Borderless, or with the white border the printer leaves.
    var paper: SheetPaper = .borderless
    /// The position when the drag started.
    @State private var dragStart: CropPosition?

    /// The position after dragging the photo by `translation` points, from `start`: the photo
    /// follows the pointer; only the overflowing directions move, within the photo's edges.
    static func dragged(_ start: CropPosition, by translation: CGSize, overflow: CGSize) -> CropPosition {
        CropPosition(x: overflow.width > 0.5 ? start.x - translation.width / overflow.width : start.x,
                     y: overflow.height > 0.5 ? start.y - translation.height / overflow.height : start.y)
    }

    var body: some View {
        if layout == .one { single } else { sheet }
    }

    private var sheet: some View {
        GeometryReader { geometry in
            let dots = CGSize(width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
            let available = CGSize(width: max(1, geometry.size.width - 24), height: max(1, geometry.size.height - 40))
            let scale = min(available.width / dots.width, available.height / dots.height)
            let size = CGSize(width: dots.width * scale, height: dots.height * scale)
            let origin = CGPoint(x: (geometry.size.width - size.width) / 2, y: (geometry.size.height - 16 - size.height) / 2)
            let area = paper.area
            let cells = PrintRaster.cells(for: layout, photos: [CGSize(width: image.width, height: image.height)], width: area.width, height: area.height,
                                          decoration: SheetDecoration(spacing: spacing))
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.white)
                    .frame(width: size.width, height: size.height)
                    .offset(x: origin.x, y: origin.y)
                ForEach(cells.indices, id: \.self) { index in
                    let cell = cells[index]
                    let rect = CGRect(x: origin.x + CGFloat(area.x + cell.x) * scale, y: origin.y + CGFloat(area.y + cell.y) * scale,
                                      width: CGFloat(cell.width) * scale, height: CGFloat(cell.height) * scale)
                    if index == 0 {
                        placedPhoto(in: cell, scale: scale)
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                    } else {
                        RoundedRectangle(cornerRadius: 3)
                            .strokeBorder(Color.gray.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .overlay(Text("\(index + 1)").font(.title3.weight(.semibold)).foregroundStyle(Color.gray))
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                            .accessibilityLabel(trf("Place of photo %d", index + 1))
                    }
                }
                Rectangle()
                    .stroke(Color.secondary, lineWidth: 1)
                    .frame(width: size.width, height: size.height)
                    .offset(x: origin.x, y: origin.y)
                Text(trf("Postcard 100 × 148 mm · %d photos per sheet: the next photos of the list fill the other places.", layout.rawValue))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: geometry.size.width)
                    .offset(y: geometry.size.height - 16)
            }
        }
    }

    /// The photo whole in its place, turned if it lies the other way, as PrintRaster places it.
    private func placedPhoto(in cell: PrintRaster.PixelRect, scale: CGFloat) -> some View {
        let turn = PrintRaster.needsTurn(width: image.width, height: image.height, area: cell)
        let width = turn ? image.height : image.width, height = turn ? image.width : image.height
        let placed = PrintRaster.placedSize(width: width, height: height, area: cell, fit: .fit)
        let w = CGFloat(placed.width) * scale, h = CGFloat(placed.height) * scale
        return Image(decorative: image, scale: 1)
            .resizable()
            .frame(width: turn ? h : w, height: turn ? w : h)
            .rotationEffect(.degrees(turn ? -90 : 0))
            .frame(width: w, height: h)
    }

    private var single: some View {
        GeometryReader { geometry in
            let landscape = image.width > image.height
            let aspect = landscape ? 148.0 / 100.0 : 100.0 / 148.0    // sheet width / height
            let available = CGSize(width: max(1, geometry.size.width - 24), height: max(1, geometry.size.height - 40))
            let sheetWidth = min(available.width, available.height * aspect)
            let sheet = CGRect(
                x: (geometry.size.width - sheetWidth) / 2,
                y: (geometry.size.height - 16 - sheetWidth / aspect) / 2,
                width: sheetWidth, height: sheetWidth / aspect
            )
            let current = position?.wrappedValue ?? .centre
            // The part of the paper printed on: all of it, or what the white border leaves.
            let dot = min(sheet.width, sheet.height) / CGFloat(PrintRaster.postcardWidth)
            let border = CGSize(width: CGFloat(landscape ? paper.area.y : paper.area.x) * dot,
                                height: CGFloat(landscape ? paper.area.x : paper.area.y) * dot)
            let printed = sheet.insetBy(dx: border.width, dy: border.height)
            // With a margin, the photo whole in what it leaves; a landscape photo is shown upright,
            // while on the sheet it is turned (its top at the sheet's left).
            let window = spacing.margin.map { margin -> CGRect in
                let area = paper.area, left = margin.window(in: area, turned: landscape)
                let x = landscape ? PrintRaster.postcardHeight - area.y - left.y - left.height : area.x + left.x
                let y = landscape ? area.x + left.x : area.y + left.y
                return CGRect(x: sheet.minX + CGFloat(x) * dot, y: sheet.minY + CGFloat(y) * dot,
                              width: CGFloat(landscape ? left.height : left.width) * dot, height: CGFloat(landscape ? left.width : left.height) * dot)
            }
            let rect = PrintLayout.imageRect(
                imageSize: CGSize(width: image.width, height: image.height), in: window ?? printed, fit: window == nil ? fit : .fit, position: current)
            let movable = fit == .fill && window == nil && position != nil
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .opacity(0.3)
                Rectangle()
                    .fill(Color.white)
                    .frame(width: sheet.width, height: sheet.height)
                    .position(x: sheet.midX, y: sheet.midY)
                ZStack(alignment: .topLeading) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX - printed.minX, y: rect.midY - printed.minY)
                }
                .frame(width: printed.width, height: printed.height)
                .clipped()
                .position(x: printed.midX, y: printed.midY)
                Rectangle()
                    .stroke(Color.secondary, lineWidth: 1)
                    .frame(width: sheet.width, height: sheet.height)
                    .position(x: sheet.midX, y: sheet.midY)
                if movable, let position {
                    // Over the whole photo, the cut-off parts included: drag to move the crop.
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .modifier(GrabPointer(isDragging: dragStart != nil))
                        .gesture(DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let start = dragStart ?? current
                                dragStart = start
                                position.wrappedValue = Self.dragged(start, by: value.translation,
                                                                     overflow: CGSize(width: rect.width - printed.width, height: rect.height - printed.height))
                            }
                            .onEnded { _ in dragStart = nil })
                        .accessibilityLabel(tr("Photo on the sheet: drag to choose which part stays on the sheet"))
                }
                Text(tr("Postcard 100 × 148 mm"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .position(x: geometry.size.width / 2, y: geometry.size.height - 8)
            }
        }
    }
}

/// The open hand over what can be dragged, closed while dragging.
private struct GrabPointer: ViewModifier {
    let isDragging: Bool
    @State private var isInside = false

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.pointerStyle(isDragging ? .grabActive : .grabIdle)
        } else {
            content
                .onContinuousHover { phase in
                    if case .active = phase { isInside = true } else { isInside = false }
                    show(dragging: isDragging)
                }
                .onChange(of: isDragging) { show(dragging: isDragging) }
                .onDisappear { if isInside { NSCursor.arrow.set() } }
        }
    }

    private func show(dragging: Bool) {
        (dragging ? NSCursor.closedHand : isInside ? .openHand : .arrow).set()
    }
}

/// Colour bar of the deviation map for the chosen scale.
private struct HeatLegend: View {
    let scale: DeltaEScale

    var body: some View {
        let stops = (0...10).map { step -> Gradient.Stop in
            let t = Float(step) / 10
            let (green, alpha) = Overlays.ramp(t)
            return Gradient.Stop(
                color: Color(red: 1, green: Double(green) / 255, blue: 0).opacity(Double(alpha) / 255),
                location: Double(t))
        }
        return RoundedRectangle(cornerRadius: 3)
            .fill(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.secondary.opacity(0.5), lineWidth: 0.5))
            .accessibilityLabel(trf("Colour scale from ΔE00 %.1f to %.1f", Double(scale.low), Double(scale.high)))
    }
}

/// An image scaled to fit, keeping its aspect ratio. The image carries its own colour space,
/// so the system shows it correctly on the display.
struct ImageFit: View {
    let image: CGImage

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
    }
}

/// Two renderings of the same photo with a draggable divider: `before` on the left,
/// `after` on the right.
struct ComparisonSlider: View {
    let before: CGImage
    let after: CGImage
    @Binding var fraction: Double

    var body: some View {
        let aspect = CGFloat(before.width) / CGFloat(max(1, before.height))
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                ImageFit(image: before)
                ImageFit(image: after)
                    .mask(alignment: .trailing) {
                        Rectangle().frame(width: width * (1 - fraction))
                    }
                Rectangle()
                    .fill(.white)
                    .frame(width: 2)
                    .shadow(radius: 1)
                    .offset(x: width * fraction - 1)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    fraction = min(1, max(0, Double(value.location.x / max(1, width))))
                }
            )
        }
        .aspectRatio(aspect, contentMode: .fit)
    }
}


/// What is under the pointer, kept apart from the panel's state (see `PreviewPanel.pointer`).
@MainActor
@Observable
final class PointerReadout {
    var reading: PixelReading?
}

/// The colour under the pointer: what the photo should look like and what the model predicts in print.
private struct ReadoutLine: View {
    let pointer: PointerReadout
    /// The colour printed is compared with the photo as adjusted, not with the file.
    let isAdjusted: Bool

    private func text(_ reading: PixelReading) -> String {
        let wanted = reading.intended, print = reading.predicted
        if isAdjusted {
            return trf("Adjusted L* %.1f a* %.1f b* %.1f  →  print L* %.1f a* %.1f b* %.1f  ·  ΔE00 %.1f",
                       wanted.l, wanted.a, wanted.b, print.l, print.a, print.b, reading.deltaE)
        }
        return trf("Original L* %.1f a* %.1f b* %.1f  →  print L* %.1f a* %.1f b* %.1f  ·  ΔE00 %.1f",
                   wanted.l, wanted.a, wanted.b, print.l, print.a, print.b, reading.deltaE)
    }

    var body: some View {
        Group {
            if let reading = pointer.reading {
                Text(text(reading))
            } else {
                Text(tr("Move the pointer over the photo to read the colour of a point."))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption.monospacedDigit())
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// On the sheet of one photo: a badge when the photo has its own frame (given on a sheet of
/// several photos, it prints on its own sheet too), and the context menu that lets it go.
private struct OwnFrameMarks: ViewModifier {
    let photo: URL?

    func body(content: Content) -> some View {
        let own = PhotoFrames.shared.ownStyle(for: photo)
        content
            .overlay(alignment: .topLeading) {
                if let own {
                    Label(trf("Its own frame: %@", own.title), systemImage: "photo.artframe")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.accentColor))
                        .padding(8)
                        .help(tr("Right-click to use the frame of all photos."))
                }
            }
            .contextMenu {
                if own != nil, let photo {
                    Button(tr("Use the frame of all photos")) { PhotoFrames.shared.clear(photo) }
                }
            }
    }
}
