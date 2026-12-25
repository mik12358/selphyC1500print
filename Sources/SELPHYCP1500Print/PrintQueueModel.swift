import AppKit
import Observation

/// The questions asked before printing, the same from the main window and from the print queue.
@MainActor
enum PrintAlerts {
    /// The notice about the printer's settings (until the user silences it); false: do not print.
    static func confirmNotice(settings: AppSettings) -> Bool {
        if settings.hidePrintNotice { return true }
        let alert = NSAlert()
        alert.messageText = tr("Before printing")
        alert.informativeText = tr("On the printer, switch Image Optimize off (Setup > Print settings): it would correct brightness and contrast again after this correction, and it resets when the printer is turned off. In the print dialog keep the SELPHY and the Postcard the app proposes, and leave scaling and any colour adjustment off.")
        alert.addButton(withTitle: tr("Continue"))
        alert.addButton(withTitle: tr("Cancel"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = tr("Don't show this again")
        let proceed = alert.runModal() == .alertFirstButtonReturn
        if proceed, alert.suppressionButton?.state == .on { settings.hidePrintNotice = true }
        return proceed
    }

    /// Asks whether to print although the printer, or the supplies count, reports a problem.
    static func confirmPrinting(despite problem: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = tr("The printer reports a problem")
        alert.informativeText = problem
        alert.addButton(withTitle: tr("Print anyway"))
        alert.addButton(withTitle: tr("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// What the printer reports and what the supplies count says about printing `sheets` sheets.
    static func problems(printer: String, sheets: Int, supplies: Supplies?) async -> String? {
        let reported = await PrintMonitor.problemBeforePrinting(printer)
        let parts = [reported, supplies?.shortage(for: sheets)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// The print queue window's work: printing the queued sheets and printing sheets of the history
/// again, following them until they are out, and what the printer reports about its supplies.
@MainActor
@Observable
final class PrintQueueModel {
    let store: PrintRecordStore
    let printService = PrintService()
    private(set) var isPrinting = false
    var status: String?
    var statusKind: MessageKind = .info
    /// The supplies the printer reports; nil: not asked yet or the print system cannot be asked.
    private(set) var printerSupplies: PrinterSupplies?
    /// The newest batch followed: the one that writes in the status line.
    @ObservationIgnored private var followRun = 0

    struct PrinterSupplies: Equatable {
        var printer: String
        var markers: [PrintQueue.Marker]
    }

    init(store: PrintRecordStore) {
        self.store = store
    }

    /// Prints the queued sheets given (in queue order), or the whole queue.
    func printQueue(_ ids: Set<PrintRecord.ID>? = nil, settings: AppSettings, in window: NSWindow?) async {
        let items = store.queue.filter { ids?.contains($0.id) ?? true }
        guard !items.isEmpty, !isPrinting else { return }
        // Each sheet is read when its turn comes; here only whether all are still there.
        let sheets: [PrintService.StoredSheet]
        do {
            sheets = try items.map { .init(file: try store.storedSheet($0.id), title: $0.title, withBorder: $0.withBorder ?? false) }
        } catch {
            report(error.localizedDescription, .error)
            return
        }
        guard await confirm(sheets: items.count, settings: settings) else { return }
        isPrinting = true
        let outcome = await printService.print(stored: sheets, remembered: settings.printChoice, in: window)
        isPrinting = false
        if let last = outcome.sent.last { settings.printChoice = PrintChoice(printer: last.printer, paper: last.paper) }
        var followed: [(PrintRecord.ID, PrintService.SentSheet)] = []
        var refitted = false
        // A sheet saved as a PDF was not printed: it stays in the queue.
        for (item, sheet) in zip(items, outcome.sent) where !sheet.isPDF {
            store.markSent(item.id, printer: sheet.printer, paper: sheet.paper, copies: sheet.copies, at: sheet.sentAt)
            if let area = sheet.area, !item.isMade(for: area) { refitted = true }
            followed.append((item.id, sheet))
        }
        reportOutcome(outcome, refitted: refitted)
        follow(followed)
    }

    /// Prints a sheet of the history again, exactly as it was made; it goes in the history as a new line.
    func printAgain(_ id: PrintRecord.ID, settings: AppSettings, in window: NSWindow?) async {
        guard let record = store.record(id), !isPrinting else { return }
        let file: URL
        do {
            file = try store.storedSheet(id)
        } catch {
            report(error.localizedDescription, .error)
            return
        }
        guard await confirm(sheets: 1, settings: settings) else { return }
        isPrinting = true
        let outcome = await printService.print(stored: [.init(file: file, title: record.title, withBorder: record.withBorder ?? false)], remembered: settings.printChoice, in: window)
        isPrinting = false
        if let last = outcome.sent.last { settings.printChoice = PrintChoice(printer: last.printer, paper: last.paper) }
        guard let sheet = outcome.printed.first else {
            reportOutcome(outcome, refitted: false)
            return
        }
        do {
            let copy = try store.duplicate(id, as: .sent, printer: sheet.printer, paper: sheet.paper, copies: sheet.copies, at: sheet.sentAt)
            reportOutcome(outcome, refitted: sheet.area.map { !record.isMade(for: $0) } ?? false)
            follow([(copy.id, sheet)])
        } catch {
            report(error.localizedDescription, .error)
        }
    }

    /// Puts a sheet of the history back in the queue (as a new sheet; the history keeps the old one).
    func queueAgain(_ id: PrintRecord.ID) {
        do {
            try store.duplicate(id, as: .queued)
            report(tr("The sheet is in the queue again."), .success)
        } catch {
            report(error.localizedDescription, .error)
        }
    }

    /// Asks the print system what the printer reports about its ink and paper.
    func refreshPrinterSupplies(settings: AppSettings) async {
        let printer = printService.proposedPrinter(remembered: settings.printChoice)
        let status = await Task.detached(priority: .utility) { PrintQueue.status(of: printer) }.value
        if let answer = status, let found = answer {
            printerSupplies = PrinterSupplies(printer: printer, markers: found.markers)
        } else {
            printerSupplies = nil
        }
    }

    // MARK: Following

    /// Follows the sheets until each is printed or cannot be followed, recording how each ended.
    /// A new print does not stop following the sheets of an earlier one: each batch is followed to
    /// its end, and only the newest one speaks in the status line.
    private func follow(_ sheets: [(PrintRecord.ID, PrintService.SentSheet)]) {
        guard !sheets.isEmpty else { return }
        followRun += 1
        let run = followRun
        let store = self.store
        Task { [weak self] in
            var notPrinted: [String] = []
            var unfollowed = 0
            for (index, (id, sheet)) in sheets.enumerated() {
                let result = await PrintMonitor.follow(sheet) { progress in
                    guard case .printing(let explanation) = progress, self?.followRun == run else { return }
                    let line = trf("Printing sheet %d of %d…", index + 1, sheets.count)
                    self?.report(explanation.map { line + " " + $0 } ?? line, .progress)
                }
                switch result {
                case .completed:
                    store.markFinished(id, printed: true)
                case .failed(let reason):
                    store.markFinished(id, printed: false, problem: reason)
                    notPrinted.append(trf("Sheet %d of %d was not printed: %@", index + 1, sheets.count, reason))
                case .printing, .unknown:
                    // Cannot be followed: the history says "sent". The next sheets are still followed.
                    unfollowed += 1
                }
            }
            guard let self, self.followRun == run else { return }
            if !notPrinted.isEmpty {
                self.report(notPrinted.joined(separator: " "), .error)
            } else if unfollowed == 0 {
                self.report(trn(sheets.count, one: "1 sheet printed.", other: "%d sheets printed."), .success)
            }
        }
    }

    // MARK: Messages

    private func confirm(sheets: Int, settings: AppSettings) async -> Bool {
        guard PrintAlerts.confirmNotice(settings: settings) else { return false }
        let printer = printService.proposedPrinter(remembered: settings.printChoice)
        if let problem = await PrintAlerts.problems(printer: printer, sheets: sheets, supplies: store.supplies),
           !PrintAlerts.confirmPrinting(despite: problem) {
            report(tr("Printing cancelled."), .info)
            return false
        }
        return true
    }

    private func reportOutcome(_ outcome: PrintService.Outcome, refitted: Bool) {
        switch outcome {
        case .sent where outcome.printed.isEmpty:
            report(PrintService.savedAsPDF, .success)
        case .sent:
            let sheets = outcome.printed
            var line = trn(sheets.count, one: "Sent 1 sheet to the printer.", other: "Sent %d sheets to the printer.")
            if refitted {
                line += " " + tr("The paper chosen is not the one the sheet was made for: the whole sheet was fitted into it.")
            }
            if let warning = outcome.printWarning {
                report(line + " " + warning, .warning)
                return
            }
            report(line, .success)
        case .cancelled:
            let sent = outcome.printed
            report(sent.isEmpty ? tr("Printing cancelled.")
                   : trn(sent.count, one: "Printing cancelled after 1 sheet.", other: "Printing cancelled after %d sheets."), .info)
        case .failed(let error, _):
            report(trf("Printing failed: %@", error.localizedDescription), .error)
        }
    }

    private func report(_ text: String, _ kind: MessageKind) {
        status = text
        statusKind = kind
    }
}
