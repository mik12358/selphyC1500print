import Observation
import SwiftUI

/// Asks how many sheets are in the paper cassette when the printer says that it was taken out and is back:
/// most often it was filled, and only the user can tell with how many sheets. The answer is for the
/// app's own count (Supplies); printing never waits for it.
@MainActor
@Observable
final class PaperReload {
    /// The question is on screen, in the windows that show it.
    var isAsking: Bool { isPending && settings.asksSheetsLoaded }
    private var isPending = false
    /// The answer being given.
    var sheets = Supplies.paperCassetteCapacity

    @ObservationIgnored private let settings: AppSettings
    /// The printer last seen without its cassette.
    @ObservationIgnored private var withoutCassette: String?

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// Everything the printer says of itself, whoever asked it.
    func note(_ status: CPNP.Status, of printer: String) {
        switch status.paper {
        case .missing?:
            withoutCassette = printer
            // Taken out again: the question comes back with it.
            isPending = false
        case .card?, .large?, .postcard?:
            guard withoutCassette == printer else { return }
            withoutCassette = nil
            guard settings.asksSheetsLoaded else { return }
            sheets = Supplies.paperCassetteCapacity
            isPending = true
        case nil:
            break
        }
    }

    func dismiss() { isPending = false }

    func neverAskAgain() {
        settings.asksSheetsLoaded = false
        isPending = false
    }
}

/// The question, in the main window and in the print queue's. Nothing waits for it.
struct PaperReloadBanner: View {
    let reload: PaperReload
    let store: PrintRecordStore

    var body: some View {
        Card(padding: Design.m) {
            VStack(alignment: .leading, spacing: Design.s) {
                Label(tr("The paper cassette is back: how many sheets are in it now?"), systemImage: "tray.and.arrow.down")
                    .lineLimit(2)
                HStack(spacing: Design.m) {
                    Stepper(value: Bindable(reload).sheets, in: 0...Supplies.paperCassetteCapacity) {
                        Text(trn(reload.sheets, one: "1 sheet", other: "%d sheets")).monospacedDigit()
                    }
                    .fixedSize()
                    Button(tr("Count them")) {
                        store.loadPaper(sheets: reload.sheets)
                        reload.dismiss()
                    }
                    .help(tr("The count of sheets left starts again from this number"))
                    Button(tr("Not now")) { reload.dismiss() }
                    Spacer(minLength: 0)
                    Button(tr("Don't ask again")) { reload.neverAskAgain() }
                        .buttonStyle(.link)
                        .help(tr("It can be asked again from Settings > General"))
                }
            }
            .font(.callout)
        }
    }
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
