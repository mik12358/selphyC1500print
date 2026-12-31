import AppKit
import SwiftUI
import Charts
import UniformTypeIdentifiers

/// Computes the statistics table and the intent comparison off the main thread, through the
/// session-wide `AnalysisStore` (results already computed are reused).
@MainActor
@Observable
final class StatisticsModel {
    private(set) var rows: [PhotoAnalysisRow] = []
    /// The statistics of the rows, by photo (for the list, which looks each photo up).
    private(set) var statistics: [URL: DeviationStatistics] = [:]
    private(set) var intentResults: [IntentResult] = []
    private(set) var done = 0
    private(set) var total = 0
    private(set) var isWorking = false
    @ObservationIgnored private var rowsRun = 0
    /// The photos and the settings of the rows.
    @ObservationIgnored private var rowsOf: RowsBase?

    private struct RowsBase: Equatable {
        var photos: [URL]
        var intent: RenderingIntent
        var blackPointCompensation: Bool
        var profile: Data
    }

    private(set) var scope: DeltaEScope?
    /// Why there is no scope or no comparison of the intents: the photo cannot be read (nil: being computed).
    private(set) var scopeError: String?
    private(set) var intentsError: String?
    private(set) var gamutPoints: [GamutPoint] = []
    private(set) var printerOutline: GamutOutline?
    @ObservationIgnored private var printerSurface: GamutSurface?
    @ObservationIgnored private var outlineDigest: Data?

    /// The lightness-chroma slice at the selected hue, with the photo's colours of that hue.
    struct SliceData {
        let printer: HueSlice
        let sRGB: HueSlice
        let points: [SlicePoint]
    }
    private(set) var slice: SliceData?
    /// Changes whenever new analysis maps arrive (another photo, intent or profile).
    private(set) var mapsVersion = 0
    @ObservationIgnored private var scopeMapsPhoto: URL?

    /// The analysis maps of the photo in the scope, kept so that changing the axis is immediate.
    @ObservationIgnored private var scopeMaps: PixelMaps?
    @ObservationIgnored private var scopeMapsKey: String?

    let store: AnalysisStore

    init(store: AnalysisStore = .shared) {
        self.store = store
    }

    /// Photos analysed at the same time. Each analysis already uses several cores for the colour
    /// conversion, so a few in parallel are enough to keep the machine busy.
    static var parallelism: Int { max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)) }

    func loadRows(photos: [URL], printerICC: Data, profileDigest: Data, intent: RenderingIntent,
                  blackPointCompensation: Bool, adjustments: [URL: PhotoAdjustments] = [:]) async {
        // A cancelled run ends after the one that replaces it has started: only the last one says it is over.
        rowsRun += 1
        let run = rowsRun
        isWorking = true
        defer { if run == rowsRun { isWorking = false } }
        // Only the adjustments of some photos changed: the rows stay on screen (and the list where it was scrolled), each
        // replaced in its place as it is worked out again.
        let base = RowsBase(photos: photos, intent: intent, blackPointCompensation: blackPointCompensation, profile: profileDigest)
        let keepsRows = rowsOf == base && rows.map(\.url) == photos
        rowsOf = base
        if !keepsRows {
            rows = []
            statistics = [:]
        }
        done = 0
        total = photos.count
        let store = store
        var results = OrderedPlaces()
        await withTaskGroup(of: (Int, PhotoAnalysisRow).self) { group in
            var next = 0
            while next < min(Self.parallelism, photos.count) {
                let index = next, url = photos[next]
                next += 1
                group.addTask(priority: .utility) {
                    Self.row(index, url: url, store: store, printerICC: printerICC, profileDigest: profileDigest,
                             intent: intent, blackPointCompensation: blackPointCompensation, adjustments: adjustments[url] ?? PhotoAdjustments.none)
                }
            }
            while let result = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                    return
                }
                if !keepsRows {
                    rows.insert(result.1, at: results.place(for: result.0))
                } else if rows[result.0] != result.1 {
                    rows[result.0] = result.1
                }
                if statistics[photos[result.0]] != result.1.statistics { statistics[photos[result.0]] = result.1.statistics }
                done += 1
                if next < photos.count {
                    let index = next, url = photos[next]
                    next += 1
                    group.addTask(priority: .utility) {
                        Self.row(index, url: url, store: store, printerICC: printerICC, profileDigest: profileDigest,
                                 intent: intent, blackPointCompensation: blackPointCompensation, adjustments: adjustments[url] ?? PhotoAdjustments.none)
                    }
                }
            }
        }
    }

    nonisolated private static func row(
        _ index: Int, url: URL, store: AnalysisStore, printerICC: Data, profileDigest: Data, intent: RenderingIntent,
        blackPointCompensation: Bool, adjustments: PhotoAdjustments
    ) -> (Int, PhotoAnalysisRow) {
        let entry = store.entries(url: url, printerICC: printerICC, profileDigest: profileDigest,
                                  intents: [intent], blackPointCompensation: blackPointCompensation, adjustments: adjustments)[0]
        return (index, entry.row)
    }

    /// The ΔE distribution of `photo` along `axis`, for the rendering intent in use.
    func loadScope(photo: URL?, printerICC: Data, profileDigest: Data, intent: RenderingIntent,
                   blackPointCompensation: Bool, axis: ScopeAxis, adjustments: PhotoAdjustments = .none) async {
        guard let photo else {
            scope = nil
            scopeError = nil
            gamutPoints = []
            return
        }
        let key = "\(photo.path)|\(intent.rawValue)|\(blackPointCompensation)|\(profileDigest.base64EncodedString())|\(adjustments.key)"
        var maps = key == scopeMapsKey ? scopeMaps : nil
        if maps == nil {
            scope = nil
            scopeError = nil
            gamutPoints = []
            var problem: String?
            do {
                maps = try await Task.detached(priority: .utility) {
                    try PreviewSession().quickAnalysis(sourceURL: photo, printerICC: printerICC, intent: intent,
                                                       blackPointCompensation: blackPointCompensation, adjustments: adjustments).maps
                }.value
            } catch {
                problem = error.localizedDescription
            }
            if Task.isCancelled { return }
            scopeError = problem
            scopeMaps = maps
            scopeMapsKey = maps == nil ? nil : key
            scopeMapsPhoto = maps == nil ? nil : photo
            mapsVersion += 1
        }
        guard let maps else {
            scope = nil
            gamutPoints = []
            return
        }
        if outlineDigest != profileDigest {
            let surface = await Task.detached(priority: .utility) { GamutSurface.printer(icc: printerICC) }.value
            if Task.isCancelled { return }
            printerSurface = surface
            printerOutline = surface?.outline
            outlineDigest = profileDigest
            mapsVersion += 1
        }
        let made = await Task.detached(priority: .utility) { (DeltaEScope.make(maps: maps, axis: axis), GamutPoint.sample(maps)) }.value
        if Task.isCancelled { return }
        scope = made.0
        gamutPoints = made.1
    }

    /// The slice and the mask on the preview for the gamut selection, from the photo's maps.
    func updateGamutSelection(_ selection: GamutSelection?, photo: URL?, highlight: GamutHighlight = .shared) async {
        guard let selection, let photo, let maps = scopeMaps, scopeMapsPhoto == photo, let surface = printerSurface else {
            slice = nil
            highlight.mask = nil
            return
        }
        let made = await Task.detached(priority: .userInitiated) {
            (SliceData(printer: HueSlice(surface: surface, hue: selection.hue), sRGB: HueSlice(surface: .sRGB, hue: selection.hue),
                       points: SlicePoint.sample(maps, selection: selection)),
             GamutSelectionMask.make(maps, selection: selection))
        }.value
        // Cleared or changed in the meantime (the window closed, too): this mask would darken the preview for nothing.
        if Task.isCancelled || highlight.selection != selection { return }
        slice = made.0
        highlight.mask = made.1.image.map {
            GamutHighlight.Mask(photo: photo, image: $0, share: made.1.share, summary: selection.summary)
        }
    }

    func loadIntents(photo: URL?, printerICC: Data, profileDigest: Data, blackPointCompensation: Bool,
                     adjustments: PhotoAdjustments = .none) async {
        intentResults = []
        intentsError = nil
        guard let photo else { return }
        let store = store
        let entries = await Task.detached(priority: .utility) {
            store.entries(url: photo, printerICC: printerICC, profileDigest: profileDigest,
                          intents: RenderingIntent.allCases, blackPointCompensation: blackPointCompensation, adjustments: adjustments)
        }.value
        if Task.isCancelled { return }
        intentResults = entries.compactMap(\.result)
        if intentResults.isEmpty { intentsError = entries.lazy.compactMap(\.row.error).first ?? tr("Cannot be read") }
    }
}

/// The views of the Statistics window, one at a time (1.2: no long scrolling page).
enum StatisticsTab: String, CaseIterable, Identifiable {
    case summary, distribution, gamut, allPhotos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .summary: tr("Summary")
        case .distribution: tr("Distribution")
        case .gamut: tr("Gamut")
        case .allPhotos: tr("All photos")
        }
    }
}

/// The Statistics window: the loaded photos on the left, and for the selected one, in tabs, the
/// summary (key numbers, histogram, lightness zones, the three rendering intents compared), the ΔE
/// distribution along the photo, its lightness or hue, and the colours against the printer gamut,
/// each next to a small copy of the photo that shows the strip or colours explored; a further tab
/// holds the sortable table of all the photos. A click selects the photo in the main window too.
/// CSV/PDF export. It can stay open next to the main window.
struct StatisticsView: View {
    static let windowID = "statistics"

    @Environment(AppSettings.self) private var settings
    @Environment(PhotoSelection.self) private var selection
    @State private var model = StatisticsModel()
    @State private var printerICC: Data?
    @State private var profileDigest: Data?
    @State private var errorMessage: String?
    @State private var sortOrder = [KeyPathComparator(\PhotoAnalysisRow.sortMean, order: .reverse)]
    @AppStorage("scopeAxis") private var scopeAxis: ScopeAxis = .width
    @AppStorage("gamutPrintShift") private var printShift: PrintShift = .corrected
    /// Any part of the window can be seen: not closed, in the Dock, or wholly behind others.
    @State private var isOnScreen = false
    @AppStorage("statisticsTab") private var tab: StatisticsTab = .summary
    private let highlight = GamutHighlight.shared

    private struct RowsKey: Equatable {
        var photos: [URL]
        var intent: RenderingIntent
        var bpc: Bool
        var profile: Data?
        var adjustments: [URL: PhotoAdjustments]
    }

    private struct ScopeKey: Equatable {
        var photo: URL?
        var intent: RenderingIntent
        var bpc: Bool
        var profile: Data?
        var axis: ScopeAxis
        var adjustments: PhotoAdjustments
    }

    private struct SliceKey: Equatable {
        var selection: GamutSelection?
        var photo: URL?
        var maps: Int
    }

    private struct IntentsKey: Equatable {
        var photo: URL?
        var bpc: Bool
        var profile: Data?
        var adjustments: PhotoAdjustments
    }

    private var photos: [URL] { selection.photos }
    private var selected: URL? { selection.selected }
    private var edits: PhotoEdits { .shared }
    /// While a slider moves, the figures wait for it to stop.
    private static func waitForTheSlider() async -> Bool {
        try? await Task.sleep(for: .milliseconds(300))
        return !Task.isCancelled
    }
    private var selectedRow: PhotoAnalysisRow? { model.rows.first { $0.url == selected } }
    /// Whether the user can see what darkens the photo in the main window.
    private var explainsTheMask: Bool { isOnScreen && tab == .gamut && !photos.isEmpty }
    private var sortedRows: [PhotoAnalysisRow] { model.rows.sorted(using: sortOrder) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if photos.isEmpty {
                placeholder
            } else if tab == .allPhotos {
                table
            } else {
                HStack(alignment: .top, spacing: 14) {
                    photoList
                        .frame(width: 220)
                    Divider()
                    // The height of the visible area sizes the photo under the distribution plot.
                    GeometryReader { viewport in
                        ScrollView {
                            tabContent(viewportHeight: viewport.size.height)
                                .padding(.trailing, 6)
                                .padding(.bottom, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(minWidth: 900, minHeight: 600)
        // Its own, appearance-aware background: without it the view had none when drawn outside a
        // real window (the light-mode snapshot came out dark), as happened to the main pane.
        .background(settings.theme.palette.windowBackground)
        .themed(settings.theme)
        .navigationTitle(tr("Colour deviation statistics"))
        .onAppear { loadProfile() }
        .onChange(of: settings.profileBookmark) { loadProfile() }
        .task(id: RowsKey(photos: photos, intent: settings.renderingIntent, bpc: settings.blackPointCompensation, profile: profileDigest,
                          adjustments: edits.all(of: photos))) {
            guard let printerICC, let profileDigest else { return }
            let adjustments = edits.all(of: photos)
            if !adjustments.isEmpty, await !Self.waitForTheSlider() { return }
            await model.loadRows(photos: photos, printerICC: printerICC, profileDigest: profileDigest,
                                 intent: settings.renderingIntent, blackPointCompensation: settings.blackPointCompensation,
                                 adjustments: adjustments)
        }
        .task(id: ScopeKey(photo: selected, intent: settings.renderingIntent, bpc: settings.blackPointCompensation,
                           profile: profileDigest, axis: scopeAxis, adjustments: edits.adjustments(of: selected))) {
            guard let printerICC, let profileDigest else { return }
            let adjustments = edits.adjustments(of: selected)
            if !adjustments.isNone, await !Self.waitForTheSlider() { return }
            await model.loadScope(photo: selected, printerICC: printerICC, profileDigest: profileDigest,
                                  intent: settings.renderingIntent, blackPointCompensation: settings.blackPointCompensation,
                                  axis: scopeAxis, adjustments: adjustments)
        }
        .onChange(of: scopeAxis) { ScopeHighlight.shared.marker = nil }
        .background(WindowVisibility { visible, closing in
            isOnScreen = visible
            if closing { highlight.clear() }
        })
        .onChange(of: explainsTheMask, initial: true) { _, explained in highlight.isExplained = explained }
        .onDisappear {
            highlight.isExplained = false
            ScopeHighlight.shared.marker = nil
            // The dimmed preview would make no sense without this window to explain it.
            highlight.clear()
        }
        .task(id: SliceKey(selection: highlight.selection, photo: selected, maps: model.mapsVersion)) {
            await model.updateGamutSelection(highlight.selection, photo: selected)
        }
        .task(id: IntentsKey(photo: selected, bpc: settings.blackPointCompensation, profile: profileDigest,
                             adjustments: edits.adjustments(of: selected))) {
            guard let printerICC, let profileDigest else { return }
            let adjustments = edits.adjustments(of: selected)
            if !adjustments.isNone, await !Self.waitForTheSlider() { return }
            await model.loadIntents(photo: selected, printerICC: printerICC, profileDigest: profileDigest,
                                    blackPointCompensation: settings.blackPointCompensation, adjustments: adjustments)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Picker(tr("View"), selection: $tab) {
                ForEach(StatisticsTab.allCases) { tab in Text(tab.title).tag(tab) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(photos.isEmpty)
            Spacer()
            Text(trf("Rendering intent in use: %@", settings.renderingIntent.title))
                .font(.callout)
                .foregroundStyle(.secondary)
            if model.isWorking {
                ProgressView(value: Double(model.done), total: Double(max(1, model.total)))
                    .frame(width: 90)
                Text(trf("Analysing %d of %d", min(model.done + 1, model.total), model.total))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button(tr("Export CSV…")) { export(csv: true) }.disabled(model.rows.isEmpty || model.isWorking)
            Button(tr("Export PDF…")) { export(csv: false) }.disabled(model.rows.isEmpty || model.isWorking)
        }
    }

    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar")
                .accessibilityHidden(true)
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(tr("Add photos in the main window to see their statistics."))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }


    // MARK: Photos and tabs

    /// The loaded photos, in the main window's order, each with its median ΔE00 and a small box
    /// plot on a scale shared by the whole list: a click selects one here and in the main window.
    private var photoList: some View {
        let scale = DeviationBoxPlot.scale(for: model.rows.compactMap(\.statistics))
        return VStack(alignment: .leading, spacing: 6) {
            Text(trn(photos.count, one: "1 photo · median ΔE00", other: "%d photos · median ΔE00"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .help(DeviationBoxPlot.explanation)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(photos, id: \.self) { url in
                        photoRow(url, scale: scale)
                    }
                }
            }
        }
    }

    private func photoRow(_ url: URL, scale: Double) -> some View {
        let statistics = model.statistics[url]
        let isSelected = url == selected
        return Button {
            selection.selected = url
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    ThumbnailView(url: url, side: 28)
                    Text(url.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(statistics.map { localized("%.1f", $0.median) } ?? "—")
                        .font(.callout.monospacedDigit().weight(.semibold))
                }
                DeviationBoxPlot(statistics: statistics, scale: scale)
                    .frame(height: 9)
                    .padding(.leading, 36)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.secondary.opacity(0.28) : Color.clear))
        }
        .buttonStyle(.plain)
        .help(DeviationBoxPlot.explanation)
        .accessibilityLabel(url.lastPathComponent)
        .accessibilityValue(statistics.map {
            trf("median ΔE00 %.1f, middle half %.1f to %.1f, 95th percentile %.1f, maximum %.1f",
                $0.median, $0.p25, $0.p75, $0.p95, $0.max)
        } ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Under the distribution plot the photo takes the rest of the visible height (at least
    /// 260 points): the plot, its captions and the footnote take about 470.
    static func distributionPhotoHeight(viewportHeight: CGFloat) -> CGFloat {
        max(260, viewportHeight - 470)
    }

    @ViewBuilder
    private func tabContent(viewportHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(selected?.lastPathComponent ?? "")
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityLabel(trf("Selected photo: %@", selected?.lastPathComponent ?? ""))
            switch tab {
            case .summary:
                detail
                intents
            case .distribution:
                VStack(alignment: .leading, spacing: 12) {
                    scopeSection
                    StatisticsPhotoView(photo: selected, marks: .distribution)
                        .frame(height: Self.distributionPhotoHeight(viewportHeight: viewportHeight))
                        .frame(maxWidth: .infinity)
                }
            case .gamut:
                gamutSection
            case .allPhotos:
                EmptyView()
            }
            Text(tr("Computed on a reduced copy of each photo, from the printer profile's model: estimates, not print measurements."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var detail: some View {
        if let row = selectedRow, let s = row.statistics {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    metric(tr("Mean"), localized("%.1f", s.mean), help: tr("Average predicted ΔE00 over the pixels of the photo."))
                    metric(tr("Median"), localized("%.1f", s.median), help: tr("Half of the pixels deviate less than this."))
                    metric(tr("95th pct"), localized("%.1f", s.p95), help: tr("95% of the pixels deviate less than this: it describes the worst areas."))
                    metric(tr("99th pct"), localized("%.1f", s.p99), help: tr("99% of the pixels deviate less than this."))
                    metric(tr("Max"), localized("%.1f", s.max), help: tr("The largest deviation of a single pixel, often an isolated saturated colour."))
                    metric(tr("ΔE > 3"), localized("%.0f%%", row.shareNotReproducible * 100),
                           help: zip(s.thresholds, s.shareAbove).map { trf("ΔE00 above %.0f: %.0f%%", Double($0), $1 * 100) }.joined(separator: "\n"))
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        histogram(s)
                        Text(tr("As a guide: ΔE00 around 1 is at the limit of visibility, 2 to 3 is visible side by side, above 6 the colour looks clearly different."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        zones(s)
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Text(tr("ΔE00 of the pixels"))
                }
            }
        } else if let error = selectedRow?.error {
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        } else {
            Text(tr("Computing…")).foregroundStyle(.secondary)
        }
    }

    private func histogram(_ s: DeviationStatistics) -> some View {
        let upper = s.histogram.last?.upper ?? 12
        // Rectangles with all four edges given (no fallback bar width), explicit axes, and the
        // axis titles as plain text: this avoids the two Charts warnings of the earlier version.
        return VStack(alignment: .leading, spacing: 2) {
            Text(tr("% of pixels")).font(.caption2).foregroundStyle(.secondary)
            Chart {
                ForEach(s.histogram) { bin in
                    RectangleMark(
                        xStart: .value("from", bin.lower), xEnd: .value("to", bin.upper),
                        yStart: .value("zero", 0.0), yEnd: .value("share", bin.share * 100)
                    )
                    .foregroundStyle(by: .value("band", DeviationBand.band(forLower: bin.lower).title))
                }
                RuleMark(x: .value("mean", min(s.mean, upper)))
                    .foregroundStyle(Color.primary.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    // Left of its line, the 95th percentile right of its own: the two labels
                    // never overlap, however close the lines are.
                    .annotation(position: .top, alignment: .trailing, spacing: 2) {
                        Text(tr("mean")).font(.caption2).foregroundStyle(.secondary).padding(.trailing, 3)
                    }
                RuleMark(x: .value("p95", min(s.p95, upper)))
                    .foregroundStyle(Color.primary.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [1, 2]))
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text(tr("95th pct")).font(.caption2).foregroundStyle(.secondary).padding(.leading, 3)
                    }
            }
            .chartForegroundStyleScale(
                domain: DeviationBand.allCases.map(\.title),
                range: DeviationBand.allCases.map(\.color)
            )
            .chartXScale(domain: 0...upper)
            .chartXAxis {
                AxisMarks(position: .bottom, values: [0, 1, 2, 3, 4, 6, 8, 10, 12]) { _ in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel(anchor: .top)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine()
                    AxisValueLabel(anchor: .trailing)
                }
            }
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 190)
            Text(tr("ΔE00 (the last bar collects everything above)")).font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func zones(_ s: DeviationStatistics) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
            GridRow {
                Text(tr("Lightness zone")).bold()
                Text(tr("Pixels")).bold()
                Text(tr("Mean")).bold()
                Text(tr("95th pct")).bold()
                Text(tr("ΔE > 3")).bold().help(tr("Share of the zone's pixels with a predicted ΔE00 above 3."))
            }
            ForEach(s.zones, id: \.zone) { zone in
                GridRow {
                    Text(zone.zone.title)
                    Text(localized("%.0f%%", zone.share * 100))
                    Text(localized("%.1f", zone.mean))
                    Text(localized("%.1f", zone.p95))
                    Text(localized("%.0f%%", zone.shareAbove * 100))
                }
            }
        }
        .font(.caption)
    }

    private var scopeSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker(tr("Along"), selection: $scopeAxis) {
                        ForEach(ScopeAxis.allCases) { axis in
                            Text(axis.title).tag(axis)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 460)
                    Spacer()
                }
                if let scope = model.scope, scope.axis == scopeAxis {
                    DeltaEScopeView(scope: scope) { fraction in markPreview(scope: scope, fraction: fraction) }
                } else if let error = model.scopeError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).frame(height: 200)
                } else {
                    Text(tr("Computing…")).foregroundStyle(.secondary).frame(height: 200)
                }
                Text(scopeExplanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(tr("ΔE00 distribution (selected photo)"))
        }
    }

    private var gamutSection: some View {
        GamutSectionView(outline: model.printerOutline, points: model.gamutPoints, slice: model.slice,
                         problem: model.scopeError, selectedPhoto: selected, printShift: $printShift)
    }

    private var scopeExplanation: String {
        switch scopeAxis {
        case .width, .height:
            tr("Each vertical line is the ΔE00 distribution of one strip of the photo, brighter where more pixels are. Move the pointer over the plot to mark the strip on the preview in the main window.")
        case .lightness:
            tr("Each vertical line is the ΔE00 distribution of the pixels of one lightness: it shows which tones (shadows, midtones, highlights) the print reproduces worst.")
        case .hue:
            tr("Each vertical line is the ΔE00 distribution of the pixels of one hue: it shows which colours the print reproduces worst.")
        }
    }

    /// For the width and height axes, marks the strip under the pointer on the main window's preview.
    private func markPreview(scope: DeltaEScope, fraction: Double?) {
        guard let fraction, let photo = selected, scope.axis == .width || scope.axis == .height else {
            ScopeHighlight.shared.marker = nil
            return
        }
        let column = scope.column(at: fraction)
        let span = 1 / Double(scope.columns)
        ScopeHighlight.shared.marker = ScopeHighlight.Marker(
            photo: photo, vertical: scope.axis == .width, start: Double(column) * span, span: span)
    }

    @ViewBuilder
    private var intents: some View {
        GroupBox(tr("Rendering intents compared (selected photo)")) {
            VStack(alignment: .leading, spacing: 8) {
                if let error = model.intentsError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if model.intentResults.isEmpty {
                    Text(tr("Computing…")).foregroundStyle(.secondary)
                } else {
                    let complete = model.intentResults.count == RenderingIntent.allCases.count
                    let best = complete ? IntentAdvisor.best(model.intentResults) : nil
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                        GridRow {
                            Text("")
                            Text(tr("Intent")).bold()
                            Text(tr("Mean")).bold()
                            Text(tr("95th pct")).bold()
                            Text(tr("ΔE > 3")).bold().help(tr("Share of pixels with a predicted ΔE00 above 3."))
                            Text(tr("Shadows lost")).bold().help(tr("Share of pixels darker than the darkest tone the print reproduces."))
                            Text(tr("Dull colours")).bold().help(tr("Share of pixels whose chroma the print reduces by more than C* 8."))
                        }
                        ForEach(model.intentResults) { result in
                            let isBest = result.intent == best?.intent
                            let weight: Font.Weight = isBest ? .semibold : .regular
                            GridRow {
                                Image(systemName: isBest ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isBest ? Color.green : Color.secondary.opacity(0.4))
                                    .accessibilityLabel(isBest ? tr("Best") : "")
                                    .accessibilityHidden(!isBest)
                                HStack(spacing: 4) {
                                    Text(result.intent.title).fontWeight(weight)
                                    if result.intent == settings.renderingIntent {
                                        Text(tr("in use")).foregroundStyle(.secondary)
                                    }
                                }
                                Text(localized("%.1f", result.meanDeltaE)).fontWeight(weight)
                                Text(localized("%.1f", result.p95DeltaE)).fontWeight(weight)
                                Text(localized("%.0f%%", result.shareNotReproducible * 100)).fontWeight(weight)
                                Text(localized("%.0f%%", result.shareBelowDarkest * 100)).fontWeight(weight)
                                Text(localized("%.0f%%", result.gamutLossShare * 100)).fontWeight(weight)
                            }
                        }
                    }
                    .font(.caption)
                    if let best {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Label(IntentAdvisor.explanation(for: best, among: model.intentResults), systemImage: "lightbulb")
                                .font(.callout)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button(trf("Use %@", best.intent.title)) { settings.renderingIntent = best.intent }
                                .disabled(settings.renderingIntent == best.intent)
                                .help(tr("Sets this rendering intent for the preview and the copies."))
                        }
                        Text(tr("The suggestion is based on the predicted deviation only: judge shadows and saturated colours in the Dark zones and Out of gamut views, and confirm with a print."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var table: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("All loaded photos")).font(.headline)
            Table(sortedRows, selection: Bindable(selection).selected, sortOrder: $sortOrder) {
                TableColumn(tr("Photo"), value: \.name) { Text($0.name).lineLimit(1).truncationMode(.middle) }
                    .width(min: 120, ideal: 200)
                TableColumn(tr("Mean"), value: \.sortMean) { number($0.statistics.map { localized("%.1f", $0.mean) }) }
                    .width(min: 44, ideal: 60)
                TableColumn(tr("Median"), value: \.sortMedian) { number($0.statistics.map { localized("%.1f", $0.median) }) }
                    .width(min: 44, ideal: 60)
                TableColumn(tr("95th pct"), value: \.sortP95) { number($0.statistics.map { localized("%.1f", $0.p95) }) }
                    .width(min: 44, ideal: 64)
                TableColumn(tr("Max"), value: \.sortMax) { number($0.statistics.map { localized("%.1f", $0.max) }) }
                    .width(min: 44, ideal: 56)
                TableColumn(tr("ΔE > 3"), value: \.sortNotReproducible) { number($0.statistics == nil ? nil : localized("%.0f%%", $0.shareNotReproducible * 100)) }
                    .width(min: 50, ideal: 64)
                TableColumn(tr("Shadows lost"), value: \.sortShadowsLost) { number($0.statistics == nil ? nil : localized("%.0f%%", $0.shareBelowDarkest * 100)) }
                    .width(min: 60, ideal: 90)
                TableColumn(tr("Dull colours"), value: \.sortDullColours) { number($0.statistics == nil ? nil : localized("%.0f%%", $0.gamutLossShare * 100)) }
                    .width(min: 60, ideal: 90)
            }
            .alternatingRowBackgrounds(.disabled)
            .scrollContentBackground(settings.theme.palette.paintsBackgrounds ? .hidden : .automatic)
            Text(tr("Click a photo to show it here and in the main window; click a column title to sort."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// A number of the table: tabular digits, a dash while it is computed.
    private func number(_ text: String?) -> some View {
        Text(text ?? "—").monospacedDigit()
    }

    /// A key number in a tile of its own, large enough to read at a glance.
    private func metric(_ title: String, _ value: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.monospacedDigit().weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.14)))
        .help(help)
        .accessibilityElement(children: .combine)
    }

    // MARK: Profile and export

    private func loadProfile() {
        do {
            guard let data = try settings.readProfile() else {
                printerICC = nil
                profileDigest = nil
                errorMessage = tr("Choose the ICC profile to see the preview.")
                return
            }
            printerICC = data
            profileDigest = ContentDigest.of(data)
            errorMessage = nil
        } catch {
            printerICC = nil
            profileDigest = nil
            errorMessage = trf("Unable to access the ICC profile: %@", error.localizedDescription)
        }
    }

    private func export(csv: Bool) {
        let rows = model.rows.sorted { $0.name < $1.name }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [csv ? .commaSeparatedText : .pdf]
        panel.nameFieldStringValue = csv ? "selphy-analysis.csv" : "selphy-analysis.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if csv {
                let text = AnalysisExport.csv(rows: rows, intent: settings.renderingIntent, blackPointCompensation: settings.blackPointCompensation)
                try Data(text.utf8).write(to: url, options: .atomic)
            } else {
                guard let data = AnalysisExport.pdf(
                    rows: rows, intent: settings.renderingIntent, intentPhoto: selected?.lastPathComponent,
                    intentResults: model.intentResults) else {
                    errorMessage = tr("The report could not be created.")
                    return
                }
                try data.write(to: url, options: .atomic)
            }
            errorMessage = nil
        } catch {
            errorMessage = trf("Saving failed: %@", error.localizedDescription)
        }
    }
}

/// Tells whether the window it is in can be seen on the screen, and when it closes: the view of a closed window can
/// live on, and its `onDisappear` cannot be relied on for that.
struct WindowVisibility: NSViewRepresentable {
    let changed: @MainActor (_ visible: Bool, _ closing: Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe(changed: changed) }
    func updateNSView(_ view: Probe, context: Context) { view.changed = changed }

    final class Probe: NSView {
        var changed: @MainActor (Bool, Bool) -> Void

        init(changed: @escaping @MainActor (Bool, Bool) -> Void) {
            self.changed = changed
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                center.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
                center.addObserver(self, selector: #selector(windowCloses), name: NSWindow.willCloseNotification, object: window)
            }
            // Not while SwiftUI is putting the views in place.
            Task { [weak self] in self?.visibilityChanged() }
        }

        @objc private func visibilityChanged() { changed(window?.occlusionState.contains(.visible) ?? false, false) }
        @objc private func windowCloses() { changed(false, true) }
    }
}

extension DeviationBand {
    var color: Color { Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1) }
}

/// The gamut part of the Statistics window: the a*-b* plot, the slice at the selected hue and the
/// controls of the selection shown on the preview.
struct GamutSectionView: View {
    let outline: GamutOutline?
    let points: [GamutPoint]
    let slice: StatisticsModel.SliceData?
    /// The photo cannot be read: there are no colours of it to show.
    var problem: String? = nil
    let selectedPhoto: URL?
    @Binding var printShift: PrintShift
    var highlight: GamutHighlight = .shared

    var body: some View {
        GroupBox(tr("Colours and printer gamut (selected photo)")) {
            VStack(alignment: .leading, spacing: 8) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if let outline = outline {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("Seen from above (a*-b*)")).font(.callout.weight(.medium))
                            GamutPlotView(printer: outline, points: points, selection: highlight.selection,
                                          onSelectHue: { selectHue($0) })
                        }
                        .frame(maxWidth: 400, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: 4) {
                            if let selection = highlight.selection, let slice = slice {
                                Text(trf("Lightness and chroma at hue %.0f°", selection.hue)).font(.callout.weight(.medium))
                                HueSlicePlotView(printer: slice.printer, sRGB: slice.sRGB, points: slice.points, shift: printShift,
                                                 region: selection.region, onRegion: { selectRegion($0) })
                            } else {
                                Text(tr("Lightness and chroma at one hue")).font(.callout.weight(.medium))
                                Text(tr("Click a hue in the plot on the left, or choose it below: here you see, at that hue, how light and how saturated the printer can go, and where the photo's colours of that hue lie."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: 400, alignment: .topLeading)
                        // The photo beside the plots, in the room left on the right: the colours
                        // selected stay bright, the rest is dimmed. The plots keep their room first.
                        StatisticsPhotoView(photo: selectedPhoto, marks: .gamut)
                            .padding(.top, 20)
                            .frame(minWidth: 220, idealWidth: 560, maxWidth: 760, alignment: .topLeading)
                            .layoutPriority(-1)
                    }
                    gamutControls
                    howToRead
                } else {
                    Text(tr("Computing…")).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The long explanation, on demand (pointer over it) instead of always on the page.
    private var howToRead: some View {
        Label(tr("How to read these plots"), systemImage: "info.circle")
            .font(.caption)
            .foregroundStyle(.secondary)
            .help(Self.explanation)
    }

    private static var explanation: String {
        tr("Seen from above, lightness is flattened: for each hue the most saturated colour the printer reaches at any lightness, against sRGB, with a sample of the photo's colours, so a colour inside the outline may still be out of reach at its own lightness. The slice at one hue shows that: a colour outside the printer's boundary there is out of reach. Drag over the slice to select a region of lightness and chroma; the selected colours stay bright on the photo next to the plots and on the preview in the main window, and the rest is dimmed. The arrows lead from a colour of the photo to the colour the model predicts in print (lightness and chroma; a small change of hue is not shown).")
    }

    private var gamutControls: some View {
        HStack(spacing: 12) {
            Text(highlight.selection.map { trf("Hue %.0f°", $0.hue) } ?? tr("Hue"))
                .font(.callout.monospacedDigit())
                .frame(minWidth: 64, alignment: .leading)
            Slider(value: Binding(get: { highlight.selection?.hue ?? 0 }, set: { selectHue($0.rounded()) }), in: 0...359)
                .frame(minWidth: 120, maxWidth: 220)
                .accessibilityLabel(tr("Hue of the slice"))
            Picker(tr("Arrows"), selection: $printShift) {
                ForEach(PrintShift.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()
            Spacer(minLength: 0)
            if let mask = highlight.mask, mask.photo == selectedPhoto {
                Text(trf("%.0f%% of the photo selected", mask.share * 100))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Button(tr("Clear selection")) { highlight.clear() }
                .disabled(highlight.selection == nil)
        }
    }

    private func selectHue(_ hue: Double?) {
        guard let hue else { return highlight.clear() }
        var selection = highlight.selection ?? GamutSelection(hue: hue)
        if selection.hue != hue { selection.region = nil }
        selection.hue = hue
        highlight.selection = selection
    }

    private func selectRegion(_ region: GamutSelection.Region?) {
        guard var selection = highlight.selection else { return }
        selection.region = region
        highlight.selection = selection
    }
}

/// A small copy of the selected photo in the Statistics window, with what is explored on it: the
/// strip under the pointer in the ΔE distribution, the colours selected in the gamut (the rest
/// dimmed). The same marks as on the main window's preview, which is unchanged.
struct StatisticsPhotoView: View {
    /// What the photo shows: each tab only its own marks (the gamut selection is kept, for the
    /// Gamut tab and the main preview, but not drawn under the distribution plot).
    enum Marks { case distribution, gamut }

    let photo: URL?
    let marks: Marks
    @State private var image: CGImage?
    /// The photo `image` is of.
    @State private var shownPhoto: URL?
    @State private var unreadable = false

    private struct PhotoKey: Equatable {
        var photo: URL?
        var adjustments: PhotoAdjustments
    }

    private var adjustments: PhotoAdjustments { PhotoEdits.shared.adjustments(of: photo) }

    private var caption: String {
        adjustments.isNone ? tr("The original photo: what you explore in the plots is shown on it.")
            : tr("The photo as adjusted: what you explore in the plots is shown on it.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(ThemePalette.middleGrey)
                if let image {
                    let aspect = CGFloat(image.width) / CGFloat(max(1, image.height))
                    ZStack {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(aspect, contentMode: .fit)
                        switch marks {
                        case .gamut: GamutMaskOverlay(photo: photo, aspect: aspect)
                        case .distribution: ScopeMarkerOverlay(photo: photo, aspect: aspect)
                        }
                    }
                    .padding(6)
                } else if unreadable {
                    Label(tr("Cannot be read"), systemImage: "exclamationmark.triangle").foregroundStyle(.white)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            // The photo's own proportions (no empty grey bands), fitted to the room given.
            .aspectRatio(image.map { CGFloat($0.width + 12) / CGFloat(max(1, $0.height + 12)) } ?? 1.5, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: PhotoKey(photo: photo, adjustments: adjustments)) {
            unreadable = false
            guard let photo else { image = nil; return }
            let adjustments = adjustments
            // While a slider of the main window moves, only its last value.
            if shownPhoto == photo { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            let made = await Task.detached(priority: .userInitiated) {
                ThumbnailCache.shared.thumbnail(url: photo, maxPixel: 1200, adjustments: adjustments)
            }.value
            // The photo chosen before this one may be ready later.
            guard !Task.isCancelled else { return }
            image = made
            shownPhoto = photo
            unreadable = made == nil
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
    }
}

/// A photo's ΔE00 at a glance, for the Statistics photo list: the box spans the middle half of the
/// pixels (25th to 75th percentile) with a line at the median, the whisker reaches the 95th
/// percentile and a dot marks the maximum (hollow at the edge when beyond the scale). A faint tick
/// marks ΔE00 3, the threshold of "not reproducible".
struct DeviationBoxPlot: View {
    let statistics: DeviationStatistics?
    /// ΔE00 at the right edge, the same for every photo of the list.
    let scale: Double

    static var explanation: String {
        tr("Box: the middle half of the pixels, with a line at the median. Whisker: up to the 95th percentile. Dot: the largest deviation. The tick marks ΔE00 3. All photos share the same scale.")
    }

    /// Room for the worst 95th percentile of the list (at least ΔE00 4, at most 12): a single
    /// extreme pixel does not squash every box.
    static func scale(for statistics: [DeviationStatistics]) -> Double {
        let widest = statistics.map(\.p95).max() ?? 0
        return min(12, max(4, widest * 1.15))
    }

    var body: some View {
        Canvas { context, size in
            let x = { (value: Double) -> CGFloat in size.width * CGFloat(min(1, max(0, value / scale))) }
            let mid = size.height / 2
            context.fill(Path(roundedRect: CGRect(x: 0, y: mid - 1, width: size.width, height: 2), cornerRadius: 1),
                         with: .color(.secondary.opacity(0.18)))
            let threshold = x(Double(DeviationStatistics.zoneThreshold))
            context.fill(Path(CGRect(x: threshold - 0.5, y: 0, width: 1, height: size.height)),
                         with: .color(.secondary.opacity(0.45)))
            guard let s = statistics else { return }
            let tint = Color.accentColor
            context.fill(Path(CGRect(x: x(s.p75), y: mid - 0.5, width: max(0, x(s.p95) - x(s.p75)), height: 1)),
                         with: .color(tint))
            context.fill(Path(CGRect(x: x(s.p95) - 0.5, y: mid - 2.5, width: 1, height: 5)), with: .color(tint))
            let box = CGRect(x: x(s.p25), y: 1, width: max(1.5, x(s.p75) - x(s.p25)), height: size.height - 2)
            context.fill(Path(roundedRect: box, cornerRadius: 1.5), with: .color(tint.opacity(0.55)))
            context.stroke(Path(roundedRect: box, cornerRadius: 1.5), with: .color(tint), lineWidth: 1)
            context.fill(Path(CGRect(x: x(s.median) - 1, y: 0, width: 2, height: size.height)), with: .color(.primary))
            let dot = CGRect(x: x(s.max) - 2.5, y: mid - 2.5, width: 5, height: 5)
                .offsetBy(dx: s.max > scale ? -2.5 : 0, dy: 0)
            if s.max > scale {
                context.stroke(Path(ellipseIn: dot), with: .color(tint), lineWidth: 1)
            } else {
                context.fill(Path(ellipseIn: dot), with: .color(tint))
            }
        }
        .accessibilityHidden(true)
    }
}
