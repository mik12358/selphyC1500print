import AppKit
import SwiftUI

/// A single-window utility: closing the last window quits the app. Without this the process stayed
/// alive with no window (the "New Window" command is removed), and could not be reopened.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Where photos opened from outside go (tests give their own).
    var incoming: IncomingPhotos = .shared

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// The photos received in an earlier session, except for those still in the list.
    func applicationWillFinishLaunching(_ notification: Notification) {
        incoming.clearFolder()
    }

    /// Photos opened with the app from the Finder (Open With, the Dock icon, the files AirDrop
    /// received) or sent from another app's Share menu through the Share extension: they join the
    /// list of the main window. Implemented here, so that SwiftUI does not open a window per file.
    func application(_ application: NSApplication, open urls: [URL]) {
        incoming.receive(urls)
        application.activate()
    }
}

@main
struct SELPHYCP1500PrintApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings: AppSettings
    @State private var selection = PhotoSelection()
    @State private var validation: ValidationModel
    @State private var printQueue: PrintQueueModel
    @State private var scanCheck: ScanCheckModel
    @State private var updates: UpdateChecker
    @State private var servers: PhotoServers
    @State private var work: WorkInProgress
    @State private var printerSettings: PrinterSettingsReader
    @State private var paperReload: PaperReload
    @State private var paperReloadPopUp: PaperReloadPopUp
    /// Whether the main window is there: it can be closed while another one stays open.
    @State private var hasMainWindow = true

    static let mainWindowID = "main"

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        let records: PrintRecordStore
        do {
            let chosen = try settings.printRecordsFolder()
            records = PrintRecordStore(folder: PrintRecordStore.folder(in: chosen), keptSheets: settings.keptSheetsForReprint)
            // Sheets queued or printed while the chosen folder could not be reached (at an
            // earlier launch) were kept in the app's own folder: they come back into the list.
            if chosen != nil, let own = PrintRecordStore.defaultFolder {
                do {
                    try records.takeIn(from: own)
                } catch {
                    records.warn(trf("The sheets kept in the app's own folder while the chosen folder could not be reached could not be moved back: %@",
                                     error.localizedDescription))
                }
            }
        } catch {
            // The chosen folder is not reachable (a disk not connected): the app's own folder for now.
            records = PrintRecordStore(keptSheets: settings.keptSheetsForReprint)
            records.warn(trf("The folder chosen for the print queue and history (%@) cannot be reached: the app's own folder is used until it is back.",
                             settings.printRecordsFolderDisplayName))
        }
        let validation = ValidationModel(settings: settings)
        // The validation sheets use ink and paper too.
        validation.sheetPrinted = { copies in records.updateSupplies { $0.consume(copies) } }
        _validation = State(initialValue: validation)
        let printerSettings = PrinterSettingsReader(settings: settings)
        _printerSettings = State(initialValue: printerSettings)
        let paperReload = PaperReload(settings: settings, store: records)
        printerSettings.heard = paperReload.note
        PrintMonitor.heard = paperReload.note
        _paperReload = State(initialValue: paperReload)
        let popUp = PaperReloadPopUp(reload: paperReload)
        popUp.follow()
        _paperReloadPopUp = State(initialValue: popUp)
        let printQueue = PrintQueueModel(store: records)
        printQueue.printerSettings = printerSettings
        _printQueue = State(initialValue: printQueue)
        _scanCheck = State(initialValue: ScanCheckModel(store: records))
        _updates = State(initialValue: UpdateChecker(settings: settings))
        let servers = PhotoServers(settings: settings)
        // The list of the last session (Shift held: an empty one), read before the app's own
        // copies of photos are removed: those still in the list stay.
        let work = WorkInProgress(settings: settings, receivedFolder: IncomingPhotos.defaultFolder, downloadFolder: servers.photoPrism.downloadFolder,
                                  immichFolder: servers.immich.downloadFolder, startEmpty: NSEvent.modifierFlags.contains(.shift))
        _work = State(initialValue: work)
        IncomingPhotos.shared.keptAtLaunch = work.keptReceived
        servers.photoPrism.clearDownloads(keeping: work.keptDownloads)
        servers.immich.clearDownloads(keeping: work.keptImmichDownloads)
        let thumbnails = PhotoService.allCases.map { servers[$0].thumbnails }
        Task.detached(priority: .background) { thumbnails.forEach { $0.trim() } }
        _servers = State(initialValue: servers)
    }

    var body: some Scene {
        WindowGroup(id: Self.mainWindowID) {
            ContentView(work: work)
                .environment(settings)
                .environment(selection)
                .environment(printQueue.store)
                .environment(printQueue)
                .environment(servers)
                .environment(printerSettings)
                .onAppear {
                    AppTheme.apply(settings.theme)
                    hasMainWindow = true
                }
                .onDisappear { hasMainWindow = false }
                .task { printQueue.resumeFollowing() }
                .onChange(of: settings.theme) { AppTheme.apply(settings.theme) }
                .modifier(AutomaticUpdateCheck(updates: updates))
        }
        .defaultSize(width: 1240, height: 780)
        .commands {
            UpdateCommands(updates: updates)
            FileCommands()
            HelpCommands()
            MainWindowCommands(isOpen: hasMainWindow)
            PrintQueueCommands()
            CommandGroup(after: .toolbar) {
                Button(tr("Full-screen view")) {
                    FullScreenController.shared.toggle(settings: settings, selection: selection)
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(selection.photos.isEmpty || !settings.hasProfile)
            }
        }
        // A window of its own (not a sheet), so that it can stay open next to the preview.
        Window(tr("Colour deviation statistics"), id: StatisticsView.windowID) {
            StatisticsView()
                .environment(settings)
                .environment(selection)
        }
        .defaultSize(width: 1100, height: 780)
        .windowResizability(.contentMinSize)
        // Advanced > Print validation assistant: the physical test, step by step (M3.3).
        Window(tr("Print validation assistant"), id: ValidationAssistantView.windowID) {
            // A saved session reopens where it was left, whatever the order of the steps.
            ValidationAssistantView(model: validation, initialStep: validation.resumeStep(profileChosen: settings.hasProfile))
                .environment(settings)
                .environment(printerSettings)
        }
        .defaultSize(width: 1040, height: 760)
        .windowResizability(.contentMinSize)
        .commands { AdvancedCommands() }
        // Advanced > Check a Print with the Scanner: a photo printed, scanned and measured.
        Window(tr("Check a Print with the Scanner"), id: ScanCheckView.windowID) {
            ScanCheckView(model: scanCheck, queue: printQueue)
                .environment(settings)
        }
        .defaultSize(width: 1000, height: 720)
        .windowResizability(.contentMinSize)
        // Window > Print Queue and History: sheets waiting, sheets printed, ink and paper left.
        Window(tr("Print Queue and History"), id: PrintQueueView.windowID) {
            PrintQueueView(model: printQueue)
                .environment(settings)
                .environment(paperReload)
        }
        .defaultSize(width: 760, height: 720)
        .windowResizability(.contentMinSize)
        // Software update: a newer release on GitHub, its notes and the download of its zip.
        Window(tr("Software Update"), id: UpdateView.windowID) {
            UpdateView()
                .environment(settings)
                .environment(updates)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Settings {
            SettingsView()
                .environment(settings)
                .environment(printQueue.store)
                .environment(servers)
                .environment(updates)
        }
    }
}

/// What the File menu can do in the main window; nil = not available now.
struct MainWindowActions {
    var addPhotos: () -> Void
    var generate: (() -> Void)?
    var save: (() -> Void)?
    var print: (() -> Void)?
    var addToQueue: (() -> Void)?
}

extension FocusedValues {
    @Entry var mainWindowActions: MainWindowActions?
}

/// The File menu: the four things the main window is for, with the standard shortcuts.
struct FileCommands: Commands {
    @FocusedValue(\.mainWindowActions) private var actions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(tr("Add Photos…")) { actions?.addPhotos() }
                .keyboardShortcut("o")
                .disabled(actions == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button(tr("Generate Corrected Copies")) { actions?.generate?() }
                .keyboardShortcut("r")
                .disabled(actions?.generate == nil)
            Button(tr("Save Corrected Copies…")) { actions?.save?() }
                .keyboardShortcut("s")
                .disabled(actions?.save == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button(tr("Print Corrected Copies…")) { actions?.print?() }
                .keyboardShortcut("p")
                .disabled(actions?.print == nil)
            Button(tr("Add to Print Queue")) { actions?.addToQueue?() }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(actions?.addToQueue == nil)
        }
    }
}

/// Window > Main Window: the way back to it when it was closed while another window stayed open
/// (the app has one main window, so there is no New Window).
struct MainWindowCommands: Commands {
    let isOpen: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(before: .windowList) {
            Button(tr("Main Window")) { openWindow(id: SELPHYCP1500PrintApp.mainWindowID) }
                .keyboardShortcut("0")
                .disabled(isOpen)
        }
    }
}

/// Window > Print Queue and History.
struct PrintQueueCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(before: .windowList) {
            Button(tr("Print Queue and History")) { openWindow(id: PrintQueueView.windowID) }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Divider()
        }
    }
}

/// The Help menu: the user guide and the release notes, on the project's site.
struct HelpCommands: Commands {
    static let guide = URL(string: "https://github.com/mik12358/selphyC1500print/blob/main/Documentation/USER_GUIDE.md")!
    static let changes = URL(string: "https://github.com/mik12358/selphyC1500print/blob/main/CHANGELOG.md")!
    static let issues = URL(string: "https://github.com/mik12358/selphyC1500print/issues")!

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button(tr("SELPHY CP1500 Print User Guide")) { NSWorkspace.shared.open(Self.guide) }
                .keyboardShortcut("?")
            Button(tr("Release Notes")) { NSWorkspace.shared.open(Self.changes) }
            Divider()
            Button(tr("Report a Problem…")) { NSWorkspace.shared.open(Self.issues) }
        }
    }
}

/// The Advanced menu.
struct AdvancedCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu(tr("Advanced")) {
            Button(tr("Print validation assistant…")) { openWindow(id: ValidationAssistantView.windowID) }
            Button(tr("Check a Print with the Scanner…")) { openWindow(id: ScanCheckView.windowID) }
        }
    }
}
