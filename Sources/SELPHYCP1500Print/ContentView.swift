import SwiftUI
import UniformTypeIdentifiers
import AppKit
import PhotoImport

/// Progress of a conversion batch, updated from a background thread through the main queue.
@MainActor
@Observable
final class ConversionProgress {
    var completed = 0
    var total = 0

    nonisolated func update(completed: Int, total: Int) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.completed = completed
                self?.total = total
            }
        }
    }
}

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PhotoSelection.self) private var selection
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    /// The print queue and history (absent where the window is shown on its own, in the tests).
    @Environment(PrintRecordStore.self) private var records: PrintRecordStore?
    /// The PhotoPrism and Immich libraries (absent where the window is shown on its own, in the tests).
    @Environment(PhotoServers.self) private var servers: PhotoServers?
    /// What the printer's own menu is set to (absent where the window is shown on its own, in the tests).
    @Environment(PrinterSettingsReader.self) private var printerSettings: PrinterSettingsReader?
    /// The work in progress kept between launches (absent where the window is shown on its own).
    private let work: WorkInProgress?
    @AppStorage("sidebarVisible") private var sidebarVisible = true
    /// What the sidebar lists: the photos to print or the library of a photo server.
    @AppStorage("sidebarSource") private var sidebarSource = SidebarSource.print
    @AppStorage("inspectorVisible") private var inspectorVisible = true
    @State private var analysis = PreviewAnalysis()
    /// The photos the copies on hand were made from, and the settings used.
    @State private var madeSources: [URL] = []
    @State private var generatedWith: CopySettings?
    /// The adjustments each copy was made with (2.3), and the copies made with others than the photo has now. The set is kept
    /// by `CopiesWatch`, so that a moving slider does not draw the whole window again; whoever acts on the copies asks
    /// `copiesToUpdate`, which is always right.
    @State private var madeAdjustments: [URL: PhotoAdjustments] = [:]
    @State private var outdatedByAdjustments: Set<URL> = []
    /// Whether black point compensation was applied to them (not the same as set: see the service).
    @State private var generatedWithBPC: Bool?
    @State private var statusKind: MessageKind = .info
    @State private var selectedPhotos: [URL]
    /// The list of the last session has been looked for: from now on the list is kept.
    @State private var workRestored = false
    /// Each photo's pixel size (EXIF orientation applied), read from its header in the background.
    @State private var photoSizes: [URL: CGSize] = [:]
    @State private var previewPhoto: URL?
    /// Where each photo goes when several share a sheet (set in the Postcard layout view).
    @State private var sheetArrangement = SheetArrangement()
    /// With *Repeat each photo*: the photos with a number of copies per sheet of their own.
    @State private var copiesPerSheet: [URL: SheetLayout] = [:]
    /// With *Fill the paper*: where the crop of each photo lies, when moved from the middle (by photo).
    @State private var cropPositions: [URL: CropPosition] = [:]
    /// Counts the copies generated: each time the preview turns to the Postcard layout.
    @State private var copiesGeneratedCount = 0
    @State private var access = PhotoAccess()
    @State private var showingPhotoPicker = false
    @State private var madeCopies: [URL] = []
    /// The photos of the list left out of the print for now.
    @State private var leftOut: Set<URL> = []
    /// The photos being converted.
    @State private var converting: [URL] = []
    /// The conversion was stopped because the photos to print changed, not by the user.
    @State private var conversionOutdated = false
    @State private var printService = PrintService()
    @State private var isPrinting = false
    /// Sheets are being made and stored for the print queue.
    @State private var isQueueing = false
    /// Counts the prints: only the newest one speaks in the status line while it is followed
    /// (earlier ones are still followed to their end, so that the history says how they ended).
    @State private var printRun = 0
    @State private var generatedFolder: URL?
    @State private var generatedSummary = ""
    @State private var showingSaveFolderPicker = false
    @State private var savedFolder: URL?
    /// Copies are being written to the folder chosen.
    @State private var isSaving = false
    @State private var isPreparing = false
    @State private var progress = ConversionProgress()
    @State private var conversionWork: Task<ColorCorrectionService.Result, Error>?
    /// nil = the initial hint, so that it follows the selected language.
    @State private var statusOverride: String?
    /// A failed conversion, shown in an alert (the status line alone was easy to miss).
    @State private var conversionError: String?

    /// What to do next, when nothing else is being reported.
    private var defaultStatus: String {
        if !settings.hasProfile { return tr("Choose the printer profile in Settings to start.") }
        if selectedPhotos.isEmpty { return tr("Add photos (JPEG, JPEG XL, HEIC, AVIF, WebP, PNG, TIFF) to see them as they will print.") }
        if printedPhotos.isEmpty { return Self.allLeftOut }
        if !generatedCopies.isEmpty && !copiesOutdated && toUpdateShown > 0 { return tr("Print and Save make the copies of the photos you adjusted again first.") }
        if !generatedCopies.isEmpty && !copiesOutdated { return tr("The corrected copies are ready: print them or save them.") }
        return trn(printedPhotos.count,
                   one: "1 photo. Check the preview, then generate the corrected copy.",
                   other: "%d photos. Check the previews, then generate the corrected copies.")
    }

    /// `initialPhotos` is only used to present the window with photos already loaded (snapshots).
    /// `copiesReady` shows them as if their corrected copies had just been made (snapshots of the
    /// banner and of the list; the photos themselves stand for the copies).
    init(initialPhotos: [URL] = [], copiesReady: Bool = false, work: WorkInProgress? = nil) {
        self.work = work
        _selectedPhotos = State(initialValue: initialPhotos)
        _previewPhoto = State(initialValue: initialPhotos.first)
        if copiesReady, let first = initialPhotos.first {
            _madeCopies = State(initialValue: initialPhotos)
            _madeSources = State(initialValue: initialPhotos)
            _generatedFolder = State(initialValue: first.deletingLastPathComponent())
            _generatedSummary = State(initialValue: "Perceptual · BPC yes")
        }
    }

    private var statusMessage: String {
        get { statusOverride ?? defaultStatus }
        nonmutating set {
            statusOverride = newValue
            statusKind = .info
        }
    }

    private func show(_ message: PrintReport.Message) {
        statusMessage = message.text
        statusKind = message.kind
    }

    /// Back to what to do next, with its plain sign.
    private func showDefaultStatus() {
        statusOverride = nil
        statusKind = .info
    }

    /// The photo shown in the preview: the chosen one, or the first when the choice is gone.
    private var currentPhoto: URL? {
        if let previewPhoto, selectedPhotos.contains(previewPhoto) { return previewPhoto }
        return selectedPhotos.first
    }

    /// The photos of the list that print.
    private var printedPhotos: [URL] { leftOut.isEmpty ? selectedPhotos : selectedPhotos.filter { !leftOut.contains($0) } }

    /// The copies on hand of the photos that print, with their photos in the same order. The copy of a photo left out
    /// stays, for when it is printed again.
    private var generatedCopies: [URL] {
        guard !leftOut.isEmpty, madeSources.count == madeCopies.count else { return madeCopies }
        return zip(madeSources, madeCopies).filter { !leftOut.contains($0.0) }.map(\.1)
    }

    private var generatedSources: [URL] {
        leftOut.isEmpty ? madeSources : madeSources.filter { !leftOut.contains($0) }
    }

    private static var allLeftOut: String { tr("No photo of the list is set to print: tick at least one.") }

    /// The formats the app reads (shared with the Share extension and the Info.plist).
    private static let supportedImageTypes = PhotoImport.contentTypes

    /// The settings the copies were made with: when they change, the copies no longer match.
    struct CopySettings: Equatable {
        var intent: RenderingIntent
        var blackPointCompensation: Bool
        var profile: Data?
    }

    private var currentCopySettings: CopySettings {
        CopySettings(intent: settings.renderingIntent, blackPointCompensation: settings.blackPointCompensation,
                     profile: settings.profileBookmark)
    }

    /// Whether the copies on hand were made with other settings than the current ones.
    private var copiesOutdated: Bool {
        !generatedCopies.isEmpty && generatedWith != nil && generatedWith != currentCopySettings
    }

    /// The state of each photo's corrected copy, for the list.
    private var copyStates: [URL: PhotoSidebar.CopyState] {
        let outdated = copiesOutdated
        return Dictionary(generatedSources.map { ($0, outdated ? .outdated : outdatedByAdjustments.contains($0) ? .adjusted : .ready) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// The photos that print whose copy was made with other adjustments, now.
    private var copiesToUpdate: Set<URL> { CopiesWatch.outdated(generatedSources, made: madeAdjustments) }

    /// How many of them the window shows.
    private var toUpdateShown: Int { generatedSources.count { outdatedByAdjustments.contains($0) } }

    /// Runs `action` on copies that match the photos: those of the photos adjusted meanwhile are made again first.
    private func withCurrentCopies(_ action: @escaping () -> Void) {
        guard !isPreparing, !isQueueing || copiesToUpdate.isEmpty else { return }
        if copiesToUpdate.isEmpty { action() } else { prepareCopies(updating: true, then: action) }
    }

    /// Not while the sheets of the queue are made from copies that would have to be made again first.
    private var cannotSave: Bool {
        generatedCopies.isEmpty || copiesOutdated || isSaving || isPreparing || isQueueing && toUpdateShown > 0
    }

    private var showsWelcome: Bool { !settings.hasProfile || selectedPhotos.isEmpty }

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { sidebarVisible ? .all : .detailOnly },
                set: { sidebarVisible = $0 != .detailOnly })
    }

    // In three parts (what follows the photos and the settings, the window, its columns): as one expression the compiler
    // gives up on it.
    var body: some View {
        window
            // Keep the Statistics window in step with the photo list and the previewed photo, and
            // follow a photo chosen there.
            .background { workKeeper }
            .background { copiesWatch }
            // The server shown turned off in Settings: back to the photos to print.
            .onChange(of: settings.usePhotoPrism) { leaveServerTurnedOff() }
            .onChange(of: settings.useImmich) { leaveServerTurnedOff() }
            .onAppear {
                leaveServerTurnedOff()   // it may have been turned off while the window was closed
                publishSelection()
            }
            .onChange(of: selectedPhotos) { publishSelection() }
            // Photos opened from the Finder, AirDrop or another app's Share menu (see IncomingPhotos):
            // those received while the window was not there yet, then each new delivery.
            .onAppear { takeIncomingPhotos() }
            // Settings > AirDrop: the photos AirDrop saves in the chosen folder, while the app is open.
            .task(id: settings.airDropFolderChanges) { await watchAirDrop() }
            .task(id: selectedPhotos) { await loadPhotoSizes() }
            // Connects to a photo server the first time its albums are shown (not at launch: the local
            // network permission is asked only of those who use it).
            // While shown, looks for photos added or removed on the server every two minutes and
            // whenever the app comes to the front (only what changed is read again).
            .task(id: library?.service) { await followLibrary() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                library?.becameActive()
            }
            .onChange(of: IncomingPhotos.shared.deliveries) { takeIncomingPhotos() }
            .onChange(of: currentPhoto) { publishSelection() }
            .onChange(of: selection.selected) { followSelection() }
            // Also while a photo server is shown: the question waits for the photos to print to be back.
            .modifier(PaperReloadWatch(reader: printerSettings))
    }

    private var columns: some View {
        // Worked out once per drawing: the sidebar, the preview and the inspector all show them.
        let sheets = library == nil ? sheetsShown : SheetsShown()
        return NavigationSplitView(columnVisibility: columnVisibility) {
            VStack(spacing: 0) {
                if sidebarSources.count > 1 {
                    Picker(tr("Sidebar"), selection: $sidebarSource) {
                        ForEach(sidebarSources) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(.horizontal, Design.m)
                    .padding(.vertical, Design.s)
                }
                if let library {
                    // Its own state (search, scrolling) for each server.
                    PhotoServerSidebar(library: library, openSettings: { showSettings(of: library.service) }).id(library.service)
                } else {
                    PhotoSidebar(
                        photos: selectedPhotos,
                        selection: currentPhoto,
                        states: copyStates,
                        resolutions: photoResolutions(on: sheets),
                        leftOut: leftOut,
                        adjusted: PhotoEdits.shared.adjusted,
                        setPrinted: setPrinted,
                        select: { previewPhoto = $0 },
                        remove: removePhoto,
                        clear: clearPhotos,
                        add: { showingPhotoPicker = true },
                        drop: { addPhotos($0) }
                    )
                }
            }
            .navigationSplitViewColumnWidth(min: Design.sidebarWidth.min, ideal: Design.sidebarWidth.ideal, max: Design.sidebarWidth.max)
        } detail: {
            // The inspector is a column of the detail rather than SwiftUI's .inspector: that one
            // looped in AppKit's constraint passes when the window is hosted outside a scene.
            HStack(spacing: 0) {
                if let library {
                    PhotoServerBrowser(library: library, addToPrint: { add($0, leftOut: $1, from: library.service) }).id(library.service)
                } else {
                    detail(sheets)
                }
                if inspectorVisible && !showsWelcome && library == nil {
                    Divider()
                    inspector(sheets)
                        .frame(width: Design.inspectorWidth.ideal)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.easeInOut(duration: 0.18), value: inspectorVisible)
        }
    }

    private var window: some View {
        columns
            // Wide enough for the three columns at their ideal widths: below it the sidebar would be
            // squeezed under its content.
            .frame(minWidth: 980, minHeight: 600)
            .themed(settings.theme)
            .navigationTitle(AppEdition.current.appName)
            .navigationSubtitle(currentPhoto?.lastPathComponent ?? "")
            .toolbar { mainToolbar }
            .alert(tr("The corrected copies could not be generated"), isPresented: Binding(
                get: { conversionError != nil },
                set: { if !$0 { conversionError = nil } })) {
                Button(tr("OK")) {}
            } message: {
                Text(conversionError ?? "")
            }
            .fileImporter(
                isPresented: $showingPhotoPicker,
                allowedContentTypes: Self.supportedImageTypes,
                allowsMultipleSelection: true,
                onCompletion: handlePhotoSelection
            )
            .fileImporter(
                isPresented: $showingSaveFolderPicker,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false,
                onCompletion: handleSaveFolderSelection
            )
            // The File menu acts on this window (Add photos, Generate, Save, Print).
            .focusedSceneValue(\.mainWindowActions, actions)
    }

    private func inspector(_ sheets: SheetsShown) -> MainInspector {
        MainInspector(analysis: analysis, openSettings: showSettings,
                      resolution: currentPhoto.flatMap { resolution(of: $0, on: sheets) }, photoSize: currentPhoto.flatMap { photoSizes[$0] },
                      hasFrame: PhotoFrames.shared.style(for: currentPhoto, default: settings.sheetStyle) != .plain,
                      isAlone: (currentPhoto.flatMap { sheets.layoutByPhoto[$0] } ?? settings.photosPerSheet) == .one,
                      layouts: Set(sheets.arrangement.layouts).union(sheets.arrangement.hasOwnCounts ? [] : [settings.photosPerSheet]),
                      hasOwnCounts: sheets.arrangement.hasOwnCounts, hasSeveralPhotos: printedPhotos.count > 1,
                      photo: currentPhoto, photos: selectedPhotos)
    }

    /// Follows the adjustments of the photos whose copies are on hand.
    private var copiesWatch: some View {
        CopiesWatch(photos: madeSources, made: madeAdjustments, outdated: $outdatedByAdjustments)
            // "Saved to…" no longer holds once a copy is to be made again.
            .onChange(of: outdatedByAdjustments) { before, now in
                // Only when one more is to be made: what a conversion has just said of those left must stay.
                guard toUpdateShown > 0, !now.isSubset(of: before) else { return }
                savedFolder = nil
                // How a print is going, or what went wrong, is not wiped by a slider: the banner says there are copies to update.
                let isOver = statusKind == .info || statusKind == .success
                if isOver, !isPreparing, !isPrinting, !isQueueing, !isSaving { showDefaultStatus() }
            }
    }

    /// What the menus can do in this window now (nil = not available).
    private var actions: MainWindowActions {
        MainWindowActions(
            addPhotos: { showingPhotoPicker = true },
            generate: generateUnavailableReason == nil && !isPreparing && !isQueueing ? { prepareCopies() } : nil,
            save: cannotSave ? nil : { saveCopies() },
            print: generatedCopies.isEmpty || isPrinting || isQueueing || copiesOutdated || isPreparing ? nil : { withCurrentCopies(printCopies) },
            addToQueue: generatedCopies.isEmpty || isPrinting || isQueueing || copiesOutdated || isPreparing || records == nil ? nil : { withCurrentCopies(addToQueue) }
        )
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { showingPhotoPicker = true } label: {
                Label(tr("Add images…"), systemImage: "plus")
            }
            .help(tr("Add photos (Command-O)"))
        }
        // The items stay the same while working (only enabled or not): the progress and the
        // Cancel button are in the status line.
        ToolbarItem(placement: .primaryAction) {
            Button { prepareCopies() } label: {
                Label(copiesOutdated ? tr("Generate again") : tr("Generate corrected copies"), systemImage: "wand.and.stars")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .disabled(generateUnavailableReason != nil || isPreparing || isQueueing)
            .help(generateUnavailableReason ?? trn(
                printedPhotos.count,
                one: "Converts the photo in the list with the printer profile into a corrected copy to print or save. The original is not changed.",
                other: "Converts the %d photos in the list with the printer profile into corrected copies to print or save. The originals are not changed."))
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { withCurrentCopies(printCopies) } label: {
                Label(tr("Print…"), systemImage: "printer")
            }
            .disabled(generatedCopies.isEmpty || isPrinting || isQueueing || copiesOutdated || isPreparing)
            .help(tr("Print the corrected copies on the SELPHY (Command-P)"))
            saveMenu
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { FullScreenController.shared.toggle(settings: settings, selection: selection) } label: {
                Label(tr("Full-screen view"), systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .help(tr("Full-screen view at full resolution on a neutral grey background (Shift-Command-F; Esc closes it)"))
            .disabled(selectedPhotos.isEmpty || !settings.hasProfile)
            Button { openWindow(id: StatisticsView.windowID) } label: {
                Label(tr("Statistics"), systemImage: "chart.bar")
            }
            .help(tr("Colour deviation statistics, intent comparison and export"))
            .disabled(selectedPhotos.isEmpty || !settings.hasProfile)
            Button { openWindow(id: PrintQueueView.windowID) } label: {
                Label(tr("Print queue"), systemImage: "tray.full")
            }
            .help(tr("Print queue and history, ink and paper left (Shift-Command-P)"))
            Button { inspectorVisible.toggle() } label: {
                Label(tr("Show or hide the inspector"), systemImage: "sidebar.trailing")
            }
            .help(tr("Show or hide the inspector (Option-Command-I)"))
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(showsWelcome)
        }
    }

    /// Save: to the remembered folder in one click, else to a folder chosen now (the banner
    /// offers another folder and forgetting the remembered one).
    private var saveMenu: some View {
        Button { saveCopies() } label: {
            Label(tr("Save"), systemImage: "square.and.arrow.down")
        }
        .disabled(cannotSave)
        .help(settings.saveFolderBookmark != nil
              ? trf("Save the copies to %@ (Command-S).", settings.saveFolderDisplayName)
              : tr("Save the copies to a folder (Command-S). Existing files are never overwritten or deleted."))
    }

    private func saveCopies() { withCurrentCopies(saveCurrentCopies) }

    private func saveCurrentCopies() {
        if settings.saveFolderBookmark != nil { saveToRememberedFolder() } else { showingSaveFolderPicker = true }
    }

    private func publishSelection() {
        if selection.photos != selectedPhotos { selection.photos = selectedPhotos }
        if selection.selected != currentPhoto { selection.selected = currentPhoto }
    }

    private func followSelection() {
        if let chosen = selection.selected {
            if chosen != currentPhoto, selectedPhotos.contains(chosen) { previewPhoto = chosen }
        } else if currentPhoto != nil {
            selection.selected = currentPhoto   // a click outside the rows: keep showing the previewed photo
        }
    }

    // MARK: Detail

    private func detail(_ sheets: SheetsShown) -> some View {
        VStack(spacing: 0) {
            if showsWelcome {
                WelcomeView(
                    profileName: settings.hasProfile ? settings.activeProfileName : nil,
                    photoCount: selectedPhotos.count,
                    openSettings: showSettings,
                    addPhotos: { showingPhotoPicker = true },
                    drop: { addPhotos($0) })
            } else {
                PreviewPanel(photo: currentPhoto, hasPhotos: true, analysis: analysis,
                             sheets: PreviewPanel.Sheets(arrangement: sheets.arrangement, photos: printedPhotos,
                                                         change: { if !settings.repeatsPhotos { rearrange($0) } },
                                                         select: { previewPhoto = $0 },
                                                         setCount: setCount,
                                                         cropPosition: { cropPositions[$0] ?? .centre }, sizes: photoSizes),
                             showLayout: copiesGeneratedCount,
                             cropPosition: currentPhoto.map { url in
                                 Binding(get: { cropPositions[url] ?? .centre },
                                         set: { cropPositions[url] = $0 == .centre ? nil : $0 })
                             })
                    .padding(Design.l)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
            }
            if !generatedCopies.isEmpty {
                copiesBanner
                    .padding(.horizontal, Design.l)
                    .padding(.bottom, Design.s)
                    // Its texts get their lines before the preview takes the rest.
                    .layoutPriority(2)
            }
            Divider()
            HStack(spacing: Design.m) {
                StatusLine(text: statusMessage, kind: isPreparing ? .progress : statusKind)
                if isPreparing {
                    ProgressView(value: Double(progress.completed), total: Double(max(1, progress.total)))
                        .frame(width: 120)
                    Text(trf("%d of %d", progress.completed, progress.total))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button(tr("Cancel")) { conversionWork?.cancel() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, Design.l)
            .padding(.vertical, Design.s)
        }
        // Explicit, appearance-aware background: without it the pane showed white under light-coloured
        // text in dark mode when the view was not drawn inside a window (and never depends on the host).
        .background(settings.theme.palette.windowBackground)
    }

    /// The corrected copies on hand: how they were made, where they are, whether they still match.
    private var copiesBanner: some View {
        Card(padding: Design.m) {
            VStack(alignment: .leading, spacing: Design.xs) {
                HStack(spacing: Design.s) {
                    if copiesOutdated {
                        Label(tr("The settings changed after these copies were made: generate them again before printing or saving."),
                              systemImage: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    } else if toUpdateShown > 0 {
                        Label(trn(toUpdateShown, one: "1 copy to update after your adjustments: Print and Save do it first.",
                                  other: "%d copies to update after your adjustments: Print and Save do it first."),
                              systemImage: "slider.horizontal.3")
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    } else {
                        Label(trn(generatedCopies.count, one: "1 copy ready", other: "%d copies ready"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        if !generatedSummary.isEmpty {
                            Text(generatedSummary).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: Design.s)
                    if records != nil {
                        Button(tr("Add to print queue")) { withCurrentCopies(addToQueue) }
                            .buttonStyle(.link)
                            .disabled(copiesOutdated || isPrinting || isQueueing || isPreparing)
                            .help(tr("Keeps the sheets, exactly as they would print now, in the print queue (Option-Command-P)"))
                    }
                    Button(tr("Show in Finder")) {
                        if let generatedFolder { NSWorkspace.shared.open(generatedFolder) }
                    }
                    .buttonStyle(.link)
                }
                .font(.callout)
                Text(settings.temporaryFolderBookmark == nil
                     ? tr("Temporary copies, removed after 24 hours: to keep them, save them to a folder.")
                     : trf("Temporary copies (in %@), removed after 24 hours: to keep them, save them to a folder.", settings.temporaryFolderDisplayName))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // At most two lines: a text fixed to its full height made the window as tall
                    // as the text at the narrowest width the split view tries.
                    .lineLimit(2)
                HStack(spacing: Design.m) {
                    if let savedFolder {
                        Label(trf("Saved to %@", savedFolder.lastPathComponent), systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                        Button(tr("Open folder")) { NSWorkspace.shared.open(savedFolder) }
                    } else if settings.saveFolderBookmark != nil {
                        Text(trf("Save goes to %@.", settings.saveFolderDisplayName))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button(settings.saveFolderBookmark != nil ? tr("Save to another folder…") : tr("Save to a folder…")) {
                        withCurrentCopies { showingSaveFolderPicker = true }
                    }
                    .disabled(cannotSave)
                    if settings.saveFolderBookmark != nil {
                        Button(trf("Forget %@", settings.saveFolderDisplayName)) { settings.clearSaveFolder() }
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
    }

    private func handleSaveFolderSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let folder = urls.first else { return }
            // Remember the folder only once it has been used successfully.
            withCurrentCopies { save(to: folder) { try? settings.chooseSaveFolder(at: folder) } }
        case .failure(let error):
            statusMessage = trf("Folder selection failed: %@", error.localizedDescription)
            statusKind = .error
        }
    }

    /// Each photo's pixels per inch on the sheet it would print on now (1.3): the layout, the white
    /// border, Fit or Fill and its frame, on the borderless Postcard.
    private func photoResolutions(on sheets: SheetsShown) -> [URL: Double] {
        var result: [URL: Double] = [:]
        for url in selectedPhotos {
            if let ppi = resolution(of: url, on: sheets) { result[url] = ppi }
        }
        return result
    }

    /// The sheets as the window shows them now.
    private struct SheetsShown {
        var arrangement = SheetArrangement()
        /// How many photos share the sheet of each photo of the list; those left out where they would print.
        var layoutByPhoto: [URL: SheetLayout] = [:]
        /// A place of the sheet of each photo that shares it: how the sheet is divided depends on all its photos.
        var cells: [URL: PrintRaster.PixelRect] = [:]
    }

    private var sheetsShown: SheetsShown {
        var shown = sheetsWithoutCells
        let area = settings.sheetPaper.area
        for (places, layout) in zip(shown.arrangement.sheets, shown.arrangement.layouts) where layout != .one {
            let decoration = SheetDecoration(style: settings.sheetStyle, styles: places.map { PhotoFrames.shared.ownStyle(for: $0) }, spacing: settings.sheetSpacing)
            let cells = PrintRaster.cells(for: layout, photos: places.map { $0.flatMap { photoSizes[$0] } }, width: area.width, height: area.height,
                                          decoration: decoration)
            for case let photo? in places { shown.cells[photo] = cells[0] }
        }
        return shown
    }

    private var sheetsWithoutCells: SheetsShown {
        if settings.repeatsPhotos { return SheetsShown(arrangement: arrangement, layoutByPhoto: copiesPerSheet) }
        let whole = wholeArrangement
        guard !leftOut.isEmpty else { return SheetsShown(arrangement: whole, layoutByPhoto: whole.layoutByPhoto) }
        let shown = whole.leavingOut(leftOut)
        return SheetsShown(arrangement: shown, layoutByPhoto: whole.layoutByPhoto.merging(shown.layoutByPhoto) { _, shown in shown })
    }

    /// One photo's pixels per inch on the sheet (the inspector needs only the photo on screen).
    private func resolution(of url: URL, on sheets: SheetsShown) -> Double? {
        guard let size = photoSizes[url] else { return nil }
        return PrintResolution.ppi(photo: size, layout: sheets.layoutByPhoto[url] ?? settings.photosPerSheet, fit: settings.printFit,
                                   style: PhotoFrames.shared.style(for: url, default: settings.sheetStyle),
                                   spacing: settings.sheetSpacing, area: settings.sheetPaper.area, cell: sheets.cells[url])
    }

    /// Reads the pixel size of the photos not read yet, off the main thread.
    private func loadPhotoSizes() async {
        let missing = selectedPhotos.filter { photoSizes[$0] == nil }
        guard !missing.isEmpty else { return }
        let sizes = await Task.detached(priority: .utility) {
            missing.compactMap { url in ImageInfo.orientedPixelSize(of: url).map { (url, $0) } }
        }.value
        guard !Task.isCancelled else { return }
        for (url, size) in sizes { photoSizes[url] = size }
    }

    /// The sheets of several photos: the arrangement chosen, kept in step with the list.
    private var arrangement: SheetArrangement {
        if settings.repeatsPhotos {
            return .repeating(printedPhotos, layout: settings.photosPerSheet, own: copiesPerSheet)
        }
        return wholeArrangement.leavingOut(leftOut)
    }

    /// The same with the places kept for the photos left out of the print.
    private var wholeArrangement: SheetArrangement {
        // Places chosen for several photos per sheet say nothing of an order for sheets of one photo.
        if settings.photosPerSheet == .one, sheetArrangement.perSheet != 1, !sheetArrangement.hasOwnCounts {
            return .listOrder(selectedPhotos, layout: .one)
        }
        return sheetArrangement.reconciled(with: selectedPhotos, layout: settings.photosPerSheet)
    }

    /// Another number of photos on one of the sheets shown (of copies, while each photo is repeated).
    private func setCount(_ layout: SheetLayout, sheet: Int) {
        var shown = arrangement
        guard shown.ranges.indices.contains(sheet) else { return }
        if settings.repeatsPhotos {
            guard let photo = shown.places[shown.ranges[sheet].lowerBound] else { return }
            copiesPerSheet[photo] = layout == settings.photosPerSheet ? nil : layout
        } else {
            shown.setCount(layout, ofSheet: sheet)
            rearrange(shown)
        }
    }

    /// The sheets changed in the Postcard layout view.
    private func rearrange(_ shown: SheetArrangement) {
        sheetArrangement = wholeArrangement.changed(to: shown, of: selectedPhotos, leavingOut: leftOut)
    }

    /// A sheet of the copies on hand: its places and how many photos it is made for.
    private struct CopySheet {
        var places: [URL?]
        var layout: SheetLayout
    }

    /// The sheets of the copies on hand that have a photo, as the Postcard layout view shows them.
    private var copySheets: [CopySheet] {
        let shown: SheetArrangement
        let places: [[URL?]]
        if generatedSources.count == generatedCopies.count {
            shown = arrangement
            places = shown.mapped(Dictionary(zip(generatedSources, generatedCopies), uniquingKeysWith: { first, _ in first }))
        } else {
            let layout = settings.photosPerSheet
            shown = settings.repeatsPhotos ? .repeating(generatedCopies, layout: layout) : .listOrder(generatedCopies, layout: layout)
            places = shown.sheets
        }
        return zip(places, shown.layouts).map { CopySheet(places: $0, layout: $1) }.filter { $0.places.contains { $0 != nil } }
    }

    /// Where the crop of each photo lies (Fill the paper), by its corrected copy.
    private var copyCropPositions: [URL: CropPosition] {
        guard generatedSources.count == generatedCopies.count else { return [:] }
        return Dictionary(zip(generatedCopies, generatedSources).compactMap { copy, source in cropPositions[source].map { (copy, $0) } },
                          uniquingKeysWith: { first, _ in first })
    }

    /// What is known of the copies on hand when a print or the queue starts. It is taken once, before
    /// anything is waited for: a photo that joins the list meanwhile (AirDrop, another app) empties
    /// the copies on hand, and the sheets on their way must keep their captions, frames and names.
    private struct CopiesOnHand {
        /// The original photo of each corrected copy.
        var originals: [URL: URL]
        /// What the photos were adjusted with when their copies were made.
        var adjustments: [URL: PhotoAdjustments]
        var settings: CopySettings
        /// Whether black point compensation was applied (an ICC v4 profile may impose it).
        var appliedBlackPointCompensation: Bool

        func original(of copy: URL) -> URL? { originals[copy] }
    }

    private var copiesOnHand: CopiesOnHand {
        let known = generatedSources.count == generatedCopies.count
        let settings = generatedWith ?? currentCopySettings
        return CopiesOnHand(
            originals: known ? Dictionary(zip(generatedCopies, generatedSources), uniquingKeysWith: { first, _ in first }) : [:],
            adjustments: madeAdjustments,
            settings: settings,
            appliedBlackPointCompensation: generatedWithBPC ?? settings.blackPointCompensation)
    }

    /// Reads the dates the frames write, off the main thread, before the sheets are made.
    private func loadDates(of sheets: [[URL?]], from copies: CopiesOnHand, look: SheetLook) async {
        guard look.style != .plain || !look.own.isEmpty else { return }
        await PhotoCaptions.shared.loadDates(for: sheets.flatMap { $0 }.compactMap { $0.flatMap(copies.original(of:)) })
    }

    /// How the sheets are to look, as chosen when *Print* or *Add to Print Queue* was clicked: a frame or a margin
    /// changed while the printer is asked goes on the next ones, and the history says what was printed.
    private struct SheetLook {
        var style: SheetStyle
        var own: [URL: SheetStyle]
        var calendarYear: Int, calendarMonth: Int
        var language: AppLanguage
        var spacing: PrintRaster.Spacing
    }

    private func look(of copies: CopiesOnHand) -> SheetLook {
        let own = copies.originals.values.map { ($0, PhotoFrames.shared.ownStyle(for: $0)) }
        return SheetLook(style: settings.sheetStyle, own: Dictionary(own.compactMap { url, style in style.map { (url, $0) } }, uniquingKeysWith: { first, _ in first }),
                         calendarYear: settings.calendarYear, calendarMonth: settings.calendarMonth, language: settings.language,
                         spacing: settings.sheetSpacing)
    }

    /// The frame, caption and date of each sheet, from the chosen style and each original photo's
    /// texts, and the white border of sheets of several photos.
    private func decorations(for sheets: [[URL?]], from copies: CopiesOnHand, look: SheetLook) throws -> [SheetDecoration] {
        let style = look.style
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        // The frame's colours converted as the copies were (they match the settings, or they
        // could not be printed).
        var colours: FrameColours?
        if style != .plain || !look.own.isEmpty, let profile = try settings.readProfile() {
            colours = try FrameColours.make(printerICC: profile, intent: copies.settings.intent,
                                            blackPointCompensation: copies.settings.blackPointCompensation,
                                            purpose: .print)
        }
        return sheets.map { places in
            let originals = places.map { $0.flatMap(copies.original(of:)) }
            let own = originals.map { $0.flatMap { look.own[$0] } }
            let plain = style == .plain && own.allSatisfy { ($0 ?? .plain) == .plain }
            return SheetDecoration(style: style, styles: own.contains { $0 != nil } ? own : [],
                            texts: plain ? [] : originals.map { PhotoCaptions.shared.texts(for: $0) },
                            calendarYear: look.calendarYear, calendarMonth: look.calendarMonth,
                            greetingYear: year, language: look.language, spacing: look.spacing,
                            colours: plain ? nil : colours)
        }
    }

    /// The frame of each photo of a sheet, when some photo has a frame of its own (nil otherwise).
    private func ownFrames(of files: [URL], from copies: CopiesOnHand) -> [String]? {
        let originals = files.map(copies.original(of:))
        guard originals.contains(where: { PhotoFrames.shared.ownStyle(for: $0) != nil }) else { return nil }
        return originals.map { PhotoFrames.shared.style(for: $0, default: settings.sheetStyle).rawValue }
    }

    /// A record of the history or of the queue for a sheet of the copies on hand.
    private func record(title: String, files: [URL], layout: SheetLayout, from copies: CopiesOnHand, printer: String, paper: String, withBorder: Bool,
                        area: PrintRaster.PixelRect, state: PrintRecord.State, sent: Date?) -> PrintRecord {
        PrintRecord(title: title, photos: files.map { (copies.original(of: $0) ?? $0).lastPathComponent },
                    intent: copies.settings.intent.rawValue, blackPointCompensation: copies.appliedBlackPointCompensation,
                    profile: settings.activeProfileName, layout: layout.rawValue, fit: settings.printFit.rawValue,
                    printer: printer, paper: paper, area: area, created: sent ?? Date(), state: state, sent: sent,
                    frame: settings.sheetStyle.rawValue, gapBetween: settings.sheetGapBetween, gapEdge: settings.sheetGapEdge,
                    frames: ownFrames(of: files, from: copies), photoPrism: serverUIDs(of: files, from: copies, in: .photoPrism),
                    immich: serverUIDs(of: files, from: copies, in: .immich), withBorder: withBorder ? true : nil,
                    margin: settings.hasPhotoMargin && layout == .one ? settings.photoMargin : nil,
                    marginBelow: settings.hasPhotoMargin && layout == .one ? settings.photoMarginBelow : nil,
                    adjustments: adjustments(of: files, from: copies))
    }

    /// The adjustments of each photo of a sheet, when some has any (nil otherwise).
    private func adjustments(of files: [URL], from copies: CopiesOnHand) -> [PhotoAdjustments]? {
        let each = files.map { copies.original(of: $0).flatMap { copies.adjustments[$0] } ?? PhotoAdjustments.none }
        return each.contains { !$0.isNone } ? each : nil
    }

    /// The server's photo of each photo of a sheet, when some came from it (nil otherwise).
    private func serverUIDs(of files: [URL], from copies: CopiesOnHand, in service: PhotoService) -> [String?]? {
        guard let library = servers?[service] else { return nil }
        let uids = files.map { copies.original(of: $0).flatMap(library.photoUID(of:)) }
        return uids.contains { $0 != nil } ? uids : nil
    }

    /// The areas to measure with the scanner on a sheet of the copies on hand, from its raster.
    private func scanCheck(of places: [URL?], raster: PrintRaster.Bitmap, area: PrintRaster.PixelRect, from copies: CopiesOnHand,
                           fit: PrintFit, layout: SheetLayout, position: CropPosition, decoration: SheetDecoration) async throws -> ScanCheck {
        guard let profile = try settings.readProfile() else { throw ScanCheckAnalysis.Problem.noPrinterProfile }
        let originals = places.map { $0.flatMap(copies.original(of:)) }, adjustments = copies.adjustments
        return try await Task.detached(priority: .userInitiated) {
            try ScanCheckAnalysis.prepare(raster: raster, area: area, originals: originals, adjustments: adjustments, layout: layout, fit: fit,
                                          position: position, decoration: decoration, printerICC: profile)
        }.value
    }

    /// Before printing or queueing sheets to be checked with the scanner: says when one of them has few
    /// even areas, and asks whether to go on.
    private func confirmScanCheck(_ sheets: [[URL?]], layouts: [SheetLayout], from copies: CopiesOnHand, fit: PrintFit,
                                  positions: [URL: CropPosition], decorations: [SheetDecoration], target: PrintService.SheetTarget) async throws -> Bool {
        var fewest = ScanCheck.most
        for (index, places) in sheets.enumerated() {
            let position = places.compactMap { $0 }.first.flatMap { positions[$0] } ?? .centre
            guard let sheet = try await PrintService.prepareSheet(places, fit: fit, layout: layouts[index], position: position,
                                                                  decoration: decorations[index], target: target) else { continue }
            let check = try await scanCheck(of: places, raster: sheet.raster, area: sheet.area, from: copies, fit: fit, layout: layouts[index],
                                            position: position, decoration: decorations[index])
            fewest = min(fewest, check.areas.count)
        }
        return ScanCheckModel.suitability(fewest).map(PrintAlerts.confirmScanCheck(despite:)) ?? true
    }

    /// Prints the generated copies after the macOS print dialog (PrintService), keeps each sheet sent in the history, then follows them until they are printed.
    private func printCopies() {
        guard !generatedCopies.isEmpty, !isPrinting, !isQueueing else { return }
        // From here on, also while the questions are asked: a second print cannot start.
        isPrinting = true
        let fit = settings.printFit
        let copySheets = self.copySheets
        let sheets = copySheets.map(\.places), layouts = copySheets.map(\.layout)
        let positions = copyCropPositions
        let withBorder = settings.printsWithBorder
        let copies = copiesOnHand, look = self.look(of: copies)
        // The line of each sheet in the history, but for what the print dialog decides (filled in below).
        let made = copySheets.map { sheet in
            record(title: "", files: sheet.places.compactMap { $0 }, layout: sheet.layout, from: copies, printer: "", paper: "", withBorder: withBorder,
                   area: settings.sheetPaper.area, state: .sent, sent: nil)
        }
        Task {
            let printer = printService.proposedPrinter(remembered: settings.printChoice)
            // A printer that does not answer is waited for: not in silence.
            let asks = !settings.hidePrintNotice
            if asks { show(.init(text: tr("Reading the printer's setting…"), kind: .progress)) }
            guard await PrintAlerts.confirmNotice(settings: settings, printer: printer, reader: printerSettings) else {
                show(.init(text: tr("Printing cancelled."), kind: .info))
                isPrinting = false
                return
            }
            printRun += 1
            let run = printRun
            show(.init(text: tr("Checking the printer…"), kind: .progress))
            let problem = await PrintAlerts.problems(printer: printer, paper: settings.printChoice.paper, sheets: sheets.count,
                                                     supplies: records?.supplies, reader: printerSettings)
            showDefaultStatus()
            if let problem,
               !PrintAlerts.confirmPrinting(despite: problem) {
                show(.init(text: tr("Printing cancelled."), kind: .info))
                isPrinting = false
                return
            }
            await loadDates(of: sheets, from: copies, look: look)
            let sheetDecorations: [SheetDecoration]
            do {
                sheetDecorations = try decorations(for: sheets, from: copies, look: look)
            } catch {
                statusMessage = trf("Printing failed: %@", error.localizedDescription)
                statusKind = .error
                isPrinting = false
                return
            }
            let checks = settings.checksWithScanner && records != nil
            if checks {
                statusMessage = tr("Choosing the areas to check with the scanner…")
                statusKind = .progress
                do {
                    let target = printService.sheetTarget(remembered: settings.printChoice, withBorder: withBorder)
                    guard try await confirmScanCheck(sheets, layouts: layouts, from: copies, fit: fit, positions: positions,
                                                     decorations: sheetDecorations, target: target) else {
                        show(.init(text: tr("Printing cancelled."), kind: .info))
                        isPrinting = false
                        return
                    }
                } catch {
                    show(.init(text: trf("Printing failed: %@", error.localizedDescription), kind: .error))
                    isPrinting = false
                    return
                }
                showDefaultStatus()
            }
            // Every sheet sent goes in the history, as the printer received it, before the next one is made: an app closed half
            // way knows what it has printed.
            let log = SentLog()
            let keep: PrintService.OnSent = { index, sheet in
                guard !sheet.isPDF else { return }
                var kept: PrintRecord.ID?
                defer {
                    var light = sheet
                    light.raster = nil
                    log.sheets.append((kept, light))
                }
                guard let records, let raster = sheet.raster, let area = sheet.area else { return }
                var scanned: ScanCheck?
                if checks, sheet.isGrayscale {
                    log.checkNote = PrintAlerts.noColoursToCheck
                } else if checks {
                    do {
                        let position = sheets[index].compactMap { $0 }.first.flatMap { positions[$0] } ?? .centre
                        let check = try await scanCheck(of: sheets[index], raster: raster, area: area, from: copies, fit: fit, layout: layouts[index],
                                                        position: position, decoration: sheetDecorations[index])
                        scanned = check.areas.isEmpty ? nil : check
                        settings.checksWithScanner = false
                    } catch {
                        log.checkProblem = error.localizedDescription
                    }
                }
                do {
                    var entry = made[index]
                    entry.title = sheet.title
                    entry.printer = sheet.printer
                    entry.paper = sheet.paper
                    entry.withBorder = sheet.withBorder ? true : nil
                    entry.area = area
                    entry.created = sheet.sentAt
                    entry.sent = sheet.sentAt
                    entry.copies = sheet.copies > 1 ? sheet.copies : nil
                    entry.scanCheck = scanned
                    entry.job = sheet.job
                    kept = try await records.add(entry, writing: raster).id
                } catch {
                    log.historyProblem = error.localizedDescription
                }
            }
            let outcome = await printService.print(sheets: sheets, layouts: layouts, fit: fit, remembered: settings.printChoice, withBorder: withBorder,
                                                   positions: positions, decorations: sheetDecorations,
                                                   recheck: PrintAlerts.recheck(asked: printer, sheets: sheets.count, records: records),
                                                   onSent: keep, in: PaperReloadPopUp.windowInUse)
            if let last = outcome.sent.last { settings.printChoice = PrintChoice(printer: last.printer, paper: last.paper) }
            let messages = PrintReport(outcome, warnings: [
                outcome.scalingWarning, outcome.paperWarning, log.historyProblem.map { trf("Not kept in the history: %@", $0) },
                log.checkProblem.map { trf("The areas to check with the scanner were not chosen: %@", $0) }, log.checkNote,
            ])
            show(messages.sent)
            isPrinting = false
            let sent = log.sheets
            if !sent.isEmpty { Task { await follow(sent.map(\.sheet), records: sent.map(\.id), run: run, reporting: messages) } }
        }
    }

    /// Keeps the sheets of the copies on hand in the print queue, made now exactly as printing
    /// them now would make them (for the printer and paper the print dialog would propose). The
    /// sheets are made and stored one at a time, off the main thread: the window stays responsive.
    private func addToQueue() {
        guard let records, !generatedCopies.isEmpty, !isPrinting, !isQueueing, !copiesOutdated else { return }
        let copySheets = self.copySheets
        let sheets = copySheets.map(\.places), layouts = copySheets.map(\.layout)
        guard !sheets.isEmpty else { return }
        let positions = copyCropPositions
        let fit = settings.printFit
        let withBorder = settings.printsWithBorder
        let target = printService.sheetTarget(remembered: settings.printChoice, withBorder: withBorder)
        // The record of each sheet is made now, with the settings of the copies on hand.
        let copies = copiesOnHand, look = self.look(of: copies)
        let made = copySheets.map { sheet in
            record(title: "", files: sheet.places.compactMap { $0 }, layout: sheet.layout, from: copies, printer: target.printer, paper: target.paper,
                   withBorder: target.withBorder, area: target.area, state: .queued, sent: nil)
        }
        let adjustmentsOfSheets = sheets.map { places in
            Dictionary(places.compactMap { $0.flatMap(copies.original(of:)) }.map { ($0, copies.adjustments[$0] ?? PhotoAdjustments.none) }, uniquingKeysWith: { first, _ in first })
        }
        // Said now, not as each sheet is stored: a photo taken off the list meanwhile was not adjusted again.
        for (record, adjustments) in zip(made, adjustmentsOfSheets) { PhotoEdits.shared.noteQueued(record.id, adjustments) }
        isQueueing = true
        Task {
            await loadDates(of: sheets, from: copies, look: look)
            var added = 0
            do {
                let sheetDecorations = try decorations(for: sheets, from: copies, look: look)
                let checks = settings.checksWithScanner
                if checks {
                    statusMessage = tr("Choosing the areas to check with the scanner…")
                    statusKind = .progress
                    guard try await confirmScanCheck(sheets, layouts: layouts, from: copies, fit: fit, positions: positions,
                                                     decorations: sheetDecorations, target: target) else {
                        showDefaultStatus()
                        isQueueing = false
                        return
                    }
                }
                for (index, places) in sheets.enumerated() {
                    statusMessage = trf("Adding sheet %d of %d to the print queue…", index + 1, sheets.count)
                    statusKind = .progress
                    let position = places.compactMap { $0 }.first.flatMap { positions[$0] } ?? .centre
                    guard let sheet = try await PrintService.prepareSheet(places, fit: fit, layout: layouts[index], position: position,
                                                                          decoration: sheetDecorations[index], target: target)
                    else { continue }
                    var entry = made[index]
                    entry.title = sheet.title
                    if checks {
                        let check = try await scanCheck(of: places, raster: sheet.raster, area: sheet.area, from: copies, fit: fit, layout: layouts[index],
                                                        position: position, decoration: sheetDecorations[index])
                        entry.scanCheck = check.areas.isEmpty ? nil : check
                    }
                    try await records.add(entry, writing: sheet.raster)
                    added += 1
                }
                if checks { settings.checksWithScanner = false }
                statusMessage = trn(added, one: "Added 1 sheet to the print queue (Window > Print Queue and History).",
                                    other: "Added %d sheets to the print queue (Window > Print Queue and History).")
                statusKind = .success
            } catch {
                statusMessage = trf("The sheets could not be added to the print queue: %@", error.localizedDescription)
                if added > 0 {
                    statusMessage += " " + trn(added, one: "1 sheet was added before the problem.",
                                               other: "%d sheets were added before the problem.")
                }
                statusKind = .error
            }
            isQueueing = false
        }
    }

    /// Reports in the status line how the sent copies print, until the last one is out, and
    /// records in the history how each ended. Every sheet is followed, also after one that did not
    /// print; a newer print takes the status line over (`run`), but this one is still followed.
    private func follow(_ sheets: [PrintService.SentSheet], records ids: [PrintRecord.ID?], run: Int,
                        reporting messages: PrintReport) async {
        var notPrinted: [String] = []
        var unfollowed = 0
        var unconfirmed: [Int] = []
        for (index, sheet) in sheets.enumerated() {
            let id = index < ids.count ? ids[index] : nil
            let result = await PrintMonitor.follow(sheet, found: { job in if let id { records?.setJob(job, for: id) } }) { progress in
                guard printRun == run, let message = messages.following(index, progress) else { return }
                show(message)
            }
            if let id { records?.markEnded(id, result) }
            switch result {
            case .completed:
                break
            case .unconfirmed:
                unconfirmed.append(index)
            case .failed(let reason):
                notPrinted.append(messages.notPrinted(index, reason: reason))
            case .connecting, .printing, .unknown:
                // Cannot be followed: the status line goes back to "sent"; the next sheets are still followed.
                unfollowed += 1
            }
        }
        guard printRun == run else { return }
        show(messages.finished(notPrinted: notPrinted, unfollowed: unfollowed, unconfirmed: unconfirmed))
    }

    private func saveToRememberedFolder() {
        do {
            guard let folder = try settings.resolveSaveFolderURL() else {
                showingSaveFolderPicker = true
                return
            }
            save(to: folder)
        } catch {
            // The folder was moved or deleted: ask again.
            settings.clearSaveFolder()
            statusMessage = tr("The save folder is no longer reachable: choose it again.")
            statusKind = .warning
            showingSaveFolderPicker = true
        }
    }

    /// Writes the copies on hand to `folder`, off the main thread (many copies, or a slow disk, take
    /// a while); `onSaved` is called once all of them are there.
    private func save(to folder: URL, onSaved: @escaping () -> Void = {}) {
        guard !isSaving, !generatedCopies.isEmpty else { return }
        isSaving = true
        let copies = generatedCopies, format = settings.outputFormat
        // What a print or a conversion says meanwhile is newer than this.
        let progress = tr("Saving the copies…")
        statusMessage = progress
        statusKind = .progress
        Task {
            defer { isSaving = false }
            do {
                let saved = try await Task.detached(priority: .userInitiated) { try ExportService.save(copies: copies, to: folder, as: format) }.value
                if generatedCopies == copies, copiesToUpdate.isEmpty { savedFolder = folder }
                onSaved()
                guard statusOverride == progress else { return }
                statusMessage = trn(saved.count, one: "Saved 1 copy to %@. Originals and existing files were not modified.", other: "Saved %d copies to %@. Originals and existing files were not modified.", folder.lastPathComponent)
                statusKind = .success
            } catch {
                statusMessage = trf("Saving failed: %@", error.localizedDescription)
                statusKind = .error
            }
        }
    }

    private func handlePhotoSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            addPhotos(urls)
        case .failure(let error):
            statusMessage = trf("Photo selection failed: %@", error.localizedDescription)
            statusKind = .error
        }
    }

    /// Adds photos to the list (used by the picker and by drag and drop); returns whether any was added.
    @discardableResult
    private func addPhotos(_ urls: [URL]) -> Bool {
        // Each photo once, also when the same one is given twice.
        var known = Set(selectedPhotos)
        let fresh = urls.filter { PhotoFiles.isSupported($0) && known.insert($0).inserted }
        guard !fresh.isEmpty else { return false }
        fresh.forEach(access.retain)
        selectedPhotos.append(contentsOf: fresh)
        if previewPhoto == nil || !selectedPhotos.contains(previewPhoto!) { previewPhoto = selectedPhotos.first }
        showDefaultStatus()   // how many photos there are and what is next
        resetGeneratedCopies()
        return true
    }

    // MARK: The work in progress

    /// Keeps the list and what belongs to its photos for the next launch.
    @ViewBuilder
    private var workKeeper: some View {
        if let work {
            WorkKeeper(work: work, photos: selectedPhotos, selected: currentPhoto, arrangement: sheetArrangement, copies: copiesPerSheet, crops: cropPositions, leftOut: leftOut,
                       isReady: workRestored, serverUID: { servers?[$1].photoUID(of: $0) })
                .task { await reopenWork() }
        }
    }

    /// Brings back the list of the last session, before the photos added meanwhile (opened with
    /// the app, or dropped while a slow disk was answering).
    private func reopenWork() async {
        guard let work, !workRestored else { return }
        // The window closed and opened again: the list it had.
        let restored = work.isRestored ? WorkInProgress.Restored(snapshot: work.current) : await work.restore()
        // A photo of the last session opened again from outside meanwhile is in both lists: it keeps its
        // place among those just opened, and has back what was typed and chosen for it.
        let already = Set(selectedPhotos)
        let returning = restored.snapshot.photos(returningTo: already)
        let photos = returning.filter { !already.contains($0.url) }
        photos.forEach { access.retain($0.url) }
        for photo in returning {
            PhotoCaptions.shared.prefill(photo.url, caption: photo.caption, place: photo.place, date: photo.date)
            if let frame = photo.frame, PhotoFrames.shared.ownStyle(for: photo.url) == nil { PhotoFrames.shared.set(frame, for: photo.url, common: settings.sheetStyle) }
            if let crop = photo.crop, cropPositions[photo.url] == nil { cropPositions[photo.url] = crop }
            if let copies = photo.copiesPerSheet, copiesPerSheet[photo.url] == nil { copiesPerSheet[photo.url] = copies }
            if photo.isLeftOut { leftOut.insert(photo.url) }
            if PhotoEdits.shared.adjustments(of: photo.url).isNone { PhotoEdits.shared.set(photo.adjustments, for: photo.url) }
            if let test = photo.testSheet, PhotoEdits.shared.testSheet(of: photo.url) == nil { PhotoEdits.shared.setTestSheet(test, for: photo.url) }
            if let uid = photo.photoPrism { servers?.photoPrism.adopt(photo.url, uid: uid) }
            if let uid = photo.immich { servers?.immich.adopt(photo.url, uid: uid) }
        }
        if !returning.isEmpty {
            sheetArrangement = .reopening(restored.snapshot.arrangement, of: restored.snapshot.photos.map(\.url),
                                          before: sheetArrangement, of: selectedPhotos, layout: settings.photosPerSheet)
            selectedPhotos = photos.map(\.url) + selectedPhotos
            if previewPhoto == nil { previewPhoto = restored.snapshot.selected ?? selectedPhotos.first }
            resetGeneratedCopies()
        }
        if restored.missing > 0 {
            statusMessage = trn(restored.missing, one: "1 photo of the last session was not found (moved, deleted or on a disk not connected) and was left out.",
                                other: "%d photos of the last session were not found (moved, deleted or on a disk not connected) and were left out.")
            statusKind = .warning
        }
        workRestored = true
    }

    /// Adds the photos received from outside the window, shows the first of them and says what
    /// happened.
    private func takeIncomingPhotos() {
        let (photos, ignored) = IncomingPhotos.shared.take()
        guard !photos.isEmpty || ignored > 0 else { return }
        let before = selectedPhotos.count
        addPhotos(photos)
        let added = selectedPhotos.count - before
        if let first = photos.first(where: { selectedPhotos.contains($0) }) { previewPhoto = first }
        let received = trn(added, one: "1 photo received was added to the list.", other: "%d photos received were added to the list.")
        if ignored > 0 {
            statusMessage = (added > 0 ? received + " " : "") + trn(ignored, one: "1 file received is not a photo the app can read (JPEG, JPEG XL, HEIC, AVIF, WebP, PNG, TIFF).",
                                other: "%d files received are not photos the app can read (JPEG, JPEG XL, HEIC, AVIF, WebP, PNG, TIFF).")
            statusKind = .warning
        } else if added > 0 {
            statusMessage = received
            statusKind = .success
        } else {
            statusMessage = tr("The photos received are already in the list.")
        }
    }

    /// Looks every two seconds for photos that AirDrop saved in the watched folder (Settings) and
    /// hands them to IncomingPhotos, like the photos opened with the app. Stops when the option is
    /// turned off or the window closes.
    private func watchAirDrop() async {
        let incoming = IncomingPhotos.shared
        let folder: URL
        do {
            guard let chosen = try settings.airDropFolder() else { incoming.airDropStatus = nil; return }
            folder = chosen
        } catch {
            AirDropWatcher.log.error("AirDrop folder cannot be opened: \(error.localizedDescription, privacy: .public)")
            incoming.airDropStatus = AirDropStatus(problem: error.localizedDescription)
            return
        }
        var watcher = AirDropWatcher(folder: folder)
        var added = 0
        let already = watcher.seenCount
        AirDropWatcher.log.info("Watching \(folder.path, privacy: .public): \(already) items already there")
        // The folder is listed only when it changed, while a file is arriving, or every 30 s.
        let changes = FolderChanges(folder: folder)
        var lastScan = Date()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            guard AirDropWatcher.shouldScan(changed: changes.consume(), deciding: watcher.isDeciding, lastScan: lastScan) else { continue }
            lastScan = Date()
            let photos = watcher.scan()
            added += photos.count
            if !photos.isEmpty { incoming.receive(photos) }
            incoming.airDropStatus = AirDropStatus(lastCheck: lastScan, readable: watcher.lastScanReadable, added: added)
        }
    }

    private func removePhoto(_ url: URL) {
        // The next photo takes its place on screen (the one before, for the last).
        if currentPhoto == url { previewPhoto = Self.neighbour(of: url, in: selectedPhotos) }
        sheetArrangement = sheetArrangement.removing(url, from: selectedPhotos, leavingOut: leftOut, layout: settings.photosPerSheet)
        selectedPhotos.removeAll { $0 == url }
        // The last photo removed leaves a new list, as Clear does.
        if selectedPhotos.isEmpty { sheetArrangement = SheetArrangement() }
        cropPositions[url] = nil
        copiesPerSheet[url] = nil
        PhotoEdits.shared.clear(url)
        access.release(url)
        if leftOut.remove(url) != nil {
            // It was not going to print: the copies of the others stay, and their conversion goes on.
            if madeSources.count == madeCopies.count, let index = madeSources.firstIndex(of: url) {
                madeSources.remove(at: index)
                madeCopies.remove(at: index)
            }
            if selectedPhotos.isEmpty { showDefaultStatus() }
            return
        }
        // What was said of the copies on hand no longer holds.
        showDefaultStatus()
        resetGeneratedCopies()
    }

    /// Whether these photos include every one that prints.
    private func covered(by photos: [URL]) -> Bool { Set(photos).isSuperset(of: printedPhotos) }

    /// Prints these photos of the list again, or leaves them out for now. The copies on hand stay as long as every
    /// photo that prints has one.
    private func setPrinted(_ urls: [URL], _ printed: Bool) {
        if printed { leftOut.subtract(urls) } else { leftOut.formUnion(urls) }
        if isPreparing, !covered(by: converting) { stopOutdatedConversion() }
        if !madeCopies.isEmpty, !covered(by: madeSources) { resetGeneratedCopies() }
        // What was saved is no longer what would be saved now.
        savedFolder = nil
        // How a print sent before is going stays: it is said again only when it changes.
        if statusKind != .progress, !isPreparing, !isPrinting, !isQueueing, !isSaving { showDefaultStatus() }
    }

    /// The photo after `url` in the list, or the one before when it is the last.
    static func neighbour(of url: URL, in photos: [URL]) -> URL? {
        guard let index = photos.firstIndex(of: url) else { return photos.first }
        return index + 1 < photos.count ? photos[index + 1] : index > 0 ? photos[index - 1] : nil
    }

    private func clearPhotos() {
        showDefaultStatus()
        selectedPhotos.removeAll()
        cropPositions.removeAll()
        copiesPerSheet.removeAll()
        PhotoEdits.shared.clearAll()
        leftOut.removeAll()
        // A new list starts with its photos in their order, not in the places left by the old one.
        sheetArrangement = SheetArrangement()
        access.releaseAll()
        previewPhoto = nil
        resetGeneratedCopies()
    }

    /// The list changed: the copies on hand go, and a conversion of the old list stops.
    private func resetGeneratedCopies() {
        stopOutdatedConversion()
        madeCopies.removeAll()
        madeSources.removeAll()
        madeAdjustments.removeAll()
        generatedWith = nil
        generatedWithBPC = nil
        generatedFolder = nil
        savedFolder = nil
    }

    private func stopOutdatedConversion() {
        guard let conversionWork else { return }
        conversionOutdated = true
        conversionWork.cancel()
    }

    /// The responder-chain action ("showSettingsWindow:") does nothing on macOS 14+: use the environment action.
    private func showSettings() { openSettings() }

    private func showSettings(of service: PhotoService) {
        SettingsNavigation.shared.requested = .server(service)
        openSettings()
    }

    /// Connects to the library shown and keeps it up to date.
    private func followLibrary() async {
        guard let library else { return }
        library.connectIfNeeded()
        while !Task.isCancelled {
            try? await Task.sleep(for: PhotoServerLibrary.checkInterval)
            if !Task.isCancelled, NSApplication.shared.isActive { library.checkForChanges() }
        }
    }

    /// What the sidebar can list: the photos to print, and the servers turned on in Settings.
    private var sidebarSources: [SidebarSource] {
        SidebarSource.allCases.filter { source in source.service.map { servers != nil && settings.uses($0) } ?? true }
    }

    /// The library the sidebar and the detail show (nil: the photos to print).
    private var library: PhotoServerLibrary? {
        guard let servers, let service = sidebarSource.service, settings.uses(service) else { return nil }
        return servers[service]
    }

    private func leaveServerTurnedOff() {
        if let service = sidebarSource.service, !settings.uses(service) { sidebarSource = .print }
    }

    /// The originals downloaded from a photo server join the list, and the window goes back to it;
    /// the status says how many were added and how many were left out.
    private func add(_ files: [URL], leftOut: String?, from service: PhotoService) {
        let before = selectedPhotos.count
        addPhotos(files)
        let added = selectedPhotos.count - before
        if let first = files.first(where: { selectedPhotos.contains($0) }) { previewPhoto = first }
        sidebarSource = .print
        var message = added == 0 ? service.alreadyListed : service.added(added)
        if let leftOut { message += " " + leftOut }
        statusMessage = message
        statusKind = leftOut != nil ? .warning : added == 0 ? .info : .success
    }

    /// Why the corrected copies cannot be generated yet, shown next to the disabled button.
    private var generateUnavailableReason: String? {
        if !settings.hasProfile { return tr("Choose the ICC profile in Settings first.") }
        if selectedPhotos.isEmpty { return tr("Add photos to the list first.") }
        if printedPhotos.isEmpty { return Self.allLeftOut }
        return nil
    }

    /// The names of a few photos and how many more there are: the status line has two lines.
    static func names(of photos: [URL], atMost shown: Int = 3) -> String {
        let names = photos.map(\.lastPathComponent)
        guard names.count > shown else { return names.joined(separator: ", ") }
        return names.prefix(shown).joined(separator: ", ") + " " + trf("and %d more", names.count - shown)
    }

    /// Makes the corrected copies. `updating`: only those of the photos adjusted since, the others are kept; `next` then goes on
    /// with what was asked (print, save, queue), if the copies still match the photos when they are ready.
    private func prepareCopies(updating: Bool = false, then next: (() -> Void)? = nil) {
        // Not while sheets are made for the queue from the copies on hand.
        guard !isQueueing, !isPreparing else { return }
        do {
            guard let profileURL = try settings.resolveProfileURL() else {
                statusMessage = tr("Choose the ICC profile in Settings first.")
                statusKind = .warning
                return
            }

            // Fixed here: a slider moved during the conversion leaves its copy to be made again.
            let adjustments = PhotoEdits.shared.all(of: selectedPhotos)
            // The copies to update of the photos left out are not made now, but stay as they are: without them the photo printed
            // again would ask for every copy to be made again, not only its own.
            let takesOver = updating && !copiesOutdated && madeSources.count == madeCopies.count
            let onHand = CopiesToMake(sources: takesOver ? madeSources : [], copies: madeCopies, made: madeAdjustments, now: adjustments, leftOut: leftOut)
            let ready = onHand.ready, waiting = onHand.waiting
            guard !printedPhotos.isEmpty else { return }
            // The good copy of a photo left out for now comes along, for when it is printed again.
            let photoURLs = selectedPhotos.filter { !leftOut.contains($0) || ready[$0] != nil }
            converting = photoURLs
            conversionOutdated = false
            // The chosen temporary folder (kept open by the settings), or the system one if it is
            // not reachable.
            let parent: URL?
            let temporaryFallback: Bool
            do {
                parent = try settings.temporaryFolder()
                temporaryFallback = false
            } catch {
                parent = nil
                temporaryFallback = true
            }
            let intent = settings.renderingIntent
            let bpc = settings.blackPointCompensation
            let copySettings = currentCopySettings
            isPreparing = true
            statusMessage = tr("Colour conversion in progress…")

            progress.update(completed: 0, total: photoURLs.count)
            let batchProgress = progress
            // prepareCopies opens the access to the bookmarked profile itself, before reading it.
            // A detached task is not cancelled with its parent: the handle is kept so that the
            // Cancel button can cancel the conversion itself.
            let work = Task.detached(priority: .userInitiated) {
                try ColorCorrectionService.prepareCopies(
                    from: photoURLs,
                    printerProfileURL: profileURL,
                    intent: intent,
                    blackPointCompensation: bpc,
                    adjustments: adjustments,
                    reusing: ready,
                    temporaryParent: parent,
                    progress: { done, total in batchProgress.update(completed: done, total: total) },
                    shouldCancel: { Task.isCancelled }
                )
            }
            conversionWork = work

            Task {
                var didUpdate = false
                do {
                    let result = try await work.value
                    // The copies on hand are always those of the list: a photo removed meanwhile must
                    // not print, and one added has no copy. One left out meanwhile keeps its copy.
                    let listed = Set(selectedPhotos)
                    let made = zip(photoURLs, result.files).filter { listed.contains($0.0) }
                    let kept = waiting.filter { listed.contains($0.photo) }
                    guard !work.isCancelled, !made.isEmpty, covered(by: photoURLs) else {
                        try? FileManager.default.removeItem(at: result.folder)
                        throw ColorCorrectionService.CorrectionError.cancelled
                    }

                    madeCopies = made.map(\.1) + kept.map(\.copy)
                    // The copies are ready to print: show how they go on the sheets.
                    if next == nil { copiesGeneratedCount += 1 }
                    madeSources = made.map(\.0) + kept.map(\.photo)
                    madeAdjustments = adjustments
                    for copy in kept { madeAdjustments[copy.photo] = copy.adjustments.isNone ? nil : copy.adjustments }
                    outdatedByAdjustments = CopiesWatch.outdated(madeSources, made: madeAdjustments)
                    generatedWith = copySettings
                    generatedWithBPC = result.effectiveBlackPointCompensation
                    generatedFolder = result.folder
                    savedFolder = nil
                    generatedSummary = trf("%@ · BPC %@", intent.title, result.effectiveBlackPointCompensation ? tr("yes") : tr("no"))
                    var message = trn(generatedCopies.count, one: "1 corrected copy generated: print it or save it.", other: "%d corrected copies generated: print them or save them.")
                    if !result.assumedSRGBSources.isEmpty {
                        message += trf(" No embedded profile (assumed sRGB): %@.", Self.names(of: result.assumedSRGBSources))
                    }
                    if temporaryFallback {
                        message += " " + trf("The chosen temporary folder (%@) cannot be reached: the system temporary folder was used.", settings.temporaryFolderDisplayName)
                    }
                    if !result.convertedSources.isEmpty {
                        message += trf(" Converted to sRGB first (grey/CMYK/Lab): %@.", Self.names(of: result.convertedSources))
                    }
                    statusMessage = message
                    statusKind = .success
                    didUpdate = true
                } catch ColorCorrectionService.CorrectionError.cancelled {
                    if selectedPhotos.isEmpty {
                        showDefaultStatus()
                    } else if conversionOutdated {
                        statusMessage = tr("The list of photos changed during the conversion: generate the corrected copies again.")
                        statusKind = .warning
                    } else {
                        statusMessage = tr("Conversion cancelled. No files were created.")
                    }
                } catch {
                    statusMessage = trf("Conversion failed: %@", error.localizedDescription)
                    statusKind = .error
                    conversionError = statusMessage
                }
                conversionWork = nil
                isPreparing = false
                guard let next, didUpdate else { return }
                if copiesToUpdate.isEmpty, !copiesOutdated {
                    next()
                } else {
                    show(.init(text: tr("The photos or the settings changed while the copies were being made: nothing was printed or saved. Ask again."), kind: .warning))
                }
            }
        } catch {
            statusMessage = trf("Unable to access the ICC profile: %@", error.localizedDescription)
            statusKind = .error
        }
    }
}

/// What becomes of the copies on hand when only those of the photos adjusted since are made again.
struct CopiesToMake {
    /// The copies still good, by their photo.
    private(set) var ready: [URL: URL] = [:]
    /// Those to update whose photo is left out of the print, with the adjustments they were made with.
    private(set) var waiting: [(photo: URL, copy: URL, adjustments: PhotoAdjustments)] = []

    init(sources: [URL], copies: [URL], made: [URL: PhotoAdjustments], now: [URL: PhotoAdjustments], leftOut: Set<URL>) {
        for (photo, copy) in zip(sources, copies) {
            let adjustments = made[photo] ?? PhotoAdjustments.none
            if adjustments == now[photo] ?? PhotoAdjustments.none {
                ready[photo] = copy
            } else if leftOut.contains(photo) {
                waiting.append((photo: photo, copy: copy, adjustments: adjustments))
            }
        }
    }
}

/// Tells the window which copies were made with other adjustments than their photo has now. A view of its own, so that
/// a moving slider draws the window again only when that changes.
private struct CopiesWatch: View {
    let photos: [URL]
    let made: [URL: PhotoAdjustments]
    @Binding var outdated: Set<URL>

    @MainActor
    static func outdated(_ photos: [URL], made: [URL: PhotoAdjustments]) -> Set<URL> {
        Set(photos.filter { PhotoEdits.shared.adjustments(of: $0) != (made[$0] ?? PhotoAdjustments.none) })
    }

    var body: some View {
        let now = Self.outdated(photos, made: made)
        Color.clear
            .onChange(of: now, initial: true) { if outdated != now { outdated = now } }
            .accessibilityHidden(true)
    }
}
