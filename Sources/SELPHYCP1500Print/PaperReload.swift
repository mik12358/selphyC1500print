import AppKit
import Observation
import SwiftUI

/// Asks how many sheets are in the paper cassette when the printer says that it was taken out and is back:
/// most often it was filled, and only the user can tell with how many sheets. The answer is for the
/// app's own count (Supplies); printing never waits for it.
@MainActor
@Observable
final class PaperReload {
    /// The question is to be on screen (PaperReloadPopUp).
    var isAsking: Bool { isPending && settings.asksSheetsLoaded }
    private var isPending = false
    /// The answer being given.
    var sheets = Supplies.paperCassetteCapacity

    @ObservationIgnored let settings: AppSettings
    /// Where the count is kept: it starts when the cassette is back, whenever the answer comes.
    @ObservationIgnored private let store: PrintRecordStore?
    /// The printer last seen without its cassette.
    @ObservationIgnored private var withoutCassette: String?

    init(settings: AppSettings, store: PrintRecordStore? = nil) {
        self.settings = settings
        self.store = store
    }

    /// Everything the printer says of itself, whoever asked it.
    func note(_ status: CPNP.Status, of printer: String) {
        switch status.paper {
        case .missing?:
            withoutCassette = printer
            // Taken out again: the question comes back with it.
            dismiss()
        case .card?, .large?, .postcard?:
            guard withoutCassette == printer else { return }
            withoutCassette = nil
            guard settings.asksSheetsLoaded else { return }
            sheets = Supplies.paperCassetteCapacity
            store?.cassetteIsBack()
            isPending = true
        case nil:
            break
        }
    }

    /// The cassette held `sheets` sheets when it was put back.
    func answer(_ sheets: Int) {
        store?.loadPaper(sheets: sheets, whenCassetteCameBack: true)
        dismiss()
    }

    /// The user said it in the print queue's window: the answer to the question while it is asked; otherwise what is in the cassette
    /// now, and a question hidden by its setting does not come back later for the same paper.
    func paperLoaded(_ sheets: Int) {
        if isAsking { return answer(sheets) }
        store?.loadPaper(sheets: sheets)
        dismiss()
    }

    func dismiss() {
        guard isPending else { return }
        isPending = false
        store?.cassetteQuestionIsOver()
    }

    func neverAskAgain() {
        settings.asksSheetsLoaded = false
        dismiss()
    }
}

/// The question, in a window of its own (`PaperReloadPopUp`). Nothing waits for it.
struct PaperReloadView: View {
    let reload: PaperReload

    var body: some View {
        VStack(alignment: .leading, spacing: Design.m) {
            Label(tr("The paper cassette is back: how many sheets did it hold when you put it in?"), systemImage: "tray.and.arrow.down")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Stepper(value: Bindable(reload).sheets, in: 0...Supplies.paperCassetteCapacity) {
                Text(trn(reload.sheets, one: "1 sheet", other: "%d sheets")).font(.title3).monospacedDigit()
            }
            .fixedSize()
            Text(tr("The sheets printed since then are subtracted by the app. Printing goes on meanwhile."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Design.m) {
                Button(tr("Don't ask again")) { reload.neverAskAgain() }
                    .buttonStyle(.link)
                    .help(tr("It can be asked again from Settings > General"))
                Spacer(minLength: 0)
                Button(tr("Not now")) { reload.dismiss() }
                Button(tr("Count them")) { reload.answer(reload.sheets) }
                    .buttonStyle(.borderedProminent)
                    .help(tr("The count of sheets left starts again from this number"))
            }
        }
        .padding(Design.l)
        .frame(width: 400)
        .background(reload.settings.theme.palette.windowBackground)
        .themed(reload.settings.theme)
    }
}

/// Shows the question above every window, those of other apps too, without taking the keyboard from any (2.4, the owner's
/// request: a strip in the app's windows was missed). Not an alert: that would hold the main thread, which hands over the
/// sheets and follows them.
@MainActor
final class PaperReloadPopUp: NSObject, NSWindowDelegate {
    private let reload: PaperReload
    /// A dialog of the app is open (that of the print, first of all): the question waits for it to close.
    private let isBusy: @MainActor () -> Bool
    private var waiting: Task<Void, Never>?
    private(set) var panel: NSPanel?

    init(reload: PaperReload, isBusy: @escaping @MainActor () -> Bool = PaperReloadPopUp.hasDialog) {
        self.reload = reload
        self.isBusy = isBusy
    }

    static func hasDialog() -> Bool {
        NSApp.modalWindow != nil || NSApp.windows.contains { $0.isSheet && $0.isVisible }
    }

    /// The window a dialog opened now belongs to: the one in use, never the question's, which can have the keyboard after a click
    /// in it and goes away by itself, with anything attached to it.
    static var windowInUse: NSWindow? { windowInUse(key: NSApp.keyWindow, main: NSApp.mainWindow) }

    static func windowInUse(key: NSWindow?, main: NSWindow?) -> NSWindow? { key is Panel ? main : key }

    final class Panel: NSPanel {}

    /// Shows and hides the window with the question, from now on.
    func follow() {
        let asks = withObservationTracking { reload.isAsking } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.follow() }
        }
        if asks { show() } else { hide() }
    }

    private func show() {
        guard waiting == nil, panel?.isVisible != true else { return }
        waiting = Task { [weak self] in
            while let self, self.isBusy() {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            guard let self, !Task.isCancelled else { return }
            self.waiting = nil
            self.open()
        }
    }

    private func hide() {
        waiting?.cancel()
        waiting = nil
        panel?.orderOut(nil)
    }

    private func open() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.title = AppEdition.current.appName
        panel.layoutIfNeeded()
        panel.center()
        panel.orderFrontRegardless()
        // One bounce of the Dock icon, when another app is in front.
        NSApp.requestUserAttention(.informationalRequest)
    }

    private func makePanel() -> NSPanel {
        let panel = Panel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 180), styleMask: [.titled, .closable, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        let content = NSHostingController(rootView: PaperReloadView(reload: reload))
        content.sizingOptions = [.preferredContentSize]
        panel.contentViewController = content
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        // An alert of the app opened meanwhile does not stop it from being answered.
        panel.worksWhenModal = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        return panel
    }

    /// Closed with its own button: not now.
    func windowWillClose(_ notification: Notification) { reload.dismiss() }
}

/// Keeps asking the printer how it is while a window shows it, so that a cassette taken out and put back is noticed.
struct PaperReloadWatch: ViewModifier {
    @Environment(AppSettings.self) private var settings
    let reader: PrinterSettingsReader?

    func body(content: Content) -> some View {
        content.task(id: settings.asksSheetsLoaded) {
            if settings.asksSheetsLoaded { await reader?.follow() }
        }
    }
}
