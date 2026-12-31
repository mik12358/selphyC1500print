import AppKit
import Observation

/// The questions asked before printing, the same from the main window and from the print queue.
@MainActor
enum PrintAlerts {
    /// The notice about the printer's settings (until the user silences it); false: do not print.
    /// It speaks of Image Optimize only when `reader` finds it on, or cannot tell.
    static func confirmNotice(settings: AppSettings, printer: String, reader: PrinterSettingsReader?) async -> Bool {
        if settings.hidePrintNotice { return true }
        let imageOptimize = await reader?.imageOptimize(on: printer)
        let alert = NSAlert()
        alert.messageText = tr("Before printing")
        alert.informativeText = noticeText(imageOptimize: imageOptimize)
        alert.addButton(withTitle: tr("Continue"))
        alert.addButton(withTitle: tr("Cancel"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = tr("Don't show this again")
        let proceed = alert.runModal() == .alertFirstButtonReturn
        if proceed, alert.suppressionButton?.state == .on { settings.hidePrintNotice = true }
        return proceed
    }

    /// `imageOptimize`: whether it is on, as read from the printer; nil when it could not be read.
    static func noticeText(imageOptimize: Bool?) -> String {
        let dialog = tr("In the print dialog keep the printer and paper proposed, and leave scaling and colour adjustments off.")
        return switch imageOptimize {
        case nil: tr("On the printer, switch Image Optimize off (Setup > Print settings): it would change the corrected colours, and it turns back on when the printer switches off. In the print dialog keep the printer and paper proposed, and leave scaling and colour adjustments off.")
        case true?: tr("Image Optimize is on: it changes the corrected colours. Switch it off on the printer before you continue (Setup > Print settings); it turns back on when the printer switches off.") + " " + dialog
        case false?: dialog
        }
    }

    /// Said of a sheet to check with the scanner that was printed in black and white.
    static var noColoursToCheck: String { tr("Printed in black and white: there are no colours to check with the scanner.") }

    /// Asks whether to print although the printer, or the supplies count, reports a problem.
    static func confirmPrinting(despite problem: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = tr("Check the printer before printing")
        alert.informativeText = problem
        alert.addButton(withTitle: tr("Print anyway"))
        alert.addButton(withTitle: tr("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Asks whether to go on with sheets that have few even areas to measure with the scanner.
    static func confirmScanCheck(despite problem: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = tr("Few even areas to check with the scanner")
        alert.informativeText = problem
        alert.addButton(withTitle: tr("Continue"))
        alert.addButton(withTitle: tr("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// What the printer reports and what the supplies count says about printing `sheets` sheets. `paper`: the one used last;
    /// after a Card or L, chosen in the print dialog, their cassettes raise no alarm.
    static func problems(printer: String, paper: String, sheets: Int, supplies: Supplies?, reader: PrinterSettingsReader?) async -> String? {
        let reported = await PrintMonitor.problemBeforePrinting(printer, onPostcard: PrinterSetup.isForPostcard(paper),
                                                                isSilent: reader?.isKnownSilent ?? false)
        let parts = [reported, supplies?.shortage(for: sheets)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The same after the print dialog, only for what it changed: another printer than `asked`, more copies.
    static func problemsOfTheDialog(asked: String, printer: String, sheets: Int, copies: Int, supplies: Supplies?) async -> String? {
        let reported = printer == asked ? nil : await PrintMonitor.problemBeforePrinting(printer)
        let parts = [reported, copies > 1 ? supplies?.shortage(for: sheets * copies) : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The question about it, for PrintService.
    static func recheck(asked: String, sheets: Int, records: PrintRecordStore?) -> PrintService.Recheck {
        { printer, copies in
            guard let problem = await problemsOfTheDialog(asked: asked, printer: printer, sheets: sheets, copies: copies,
                                                          supplies: records?.supplies) else { return true }
            return confirmPrinting(despite: problem)
        }
    }
}

/// What became of the sheets of one print, filled in as they are sent.
@MainActor
final class SentLog {
    /// The sheets that went to the printer, each with its line in the history (nil: it could not be kept).
    var sheets: [(id: PrintRecord.ID?, sheet: PrintService.SentSheet)] = []
    var refitted = false, uncheckable = false
    var historyProblem: String?, checkProblem: String?, checkNote: String?
}

/// The print queue window's work: printing the queued sheets and printing sheets of the history
/// again, following them until they are out, and what the printer reports about its supplies.
@MainActor
@Observable
final class PrintQueueModel {
    let store: PrintRecordStore
    let printService = PrintService()
    /// What the printer's own menu is set to, for the notice before printing (absent in the tests).
    @ObservationIgnored var printerSettings: PrinterSettingsReader?
    private(set) var isPrinting = false
    var status: String?
    var statusKind: MessageKind = .info
    /// The supplies the printer reports; nil: not asked yet or the print system cannot be asked.
    private(set) var printerSupplies: PrinterSupplies?
    /// The newest batch followed: the one that writes in the status line.
    @ObservationIgnored private var followRun = 0
    @ObservationIgnored private var hasResumed = false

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
        // From here on, also while the questions are asked: a second print cannot start.
        isPrinting = true
        defer { isPrinting = false }
        // Each sheet is read when its turn comes; here only whether all are still there.
        let sheets: [PrintService.StoredSheet]
        do {
            sheets = try items.map { .init(file: try store.storedSheet($0.id), title: $0.title, withBorder: $0.withBorder ?? false) }
        } catch {
            report(error.localizedDescription, .error)
            return
        }
        guard await confirm(sheets: items.count, settings: settings) else { return }
        clearStatus()
        let log = SentLog()
        // Each sheet leaves the queue as soon as it is handed over: an app closed before the last one would
        // otherwise propose them all again.
        let store = self.store
        let sent: PrintService.OnSent = { index, sheet in
            // Saved as a PDF it was not printed: it stays in the queue.
            guard !sheet.isPDF else { return }
            let item = items[index]
            store.markSent(item.id, printer: sheet.printer, paper: sheet.paper, copies: sheet.copies, job: sheet.job, at: sheet.sentAt)
            let isRefitted = sheet.area.map { !item.isMade(for: $0) } ?? false
            if isRefitted { log.refitted = true }
            if sheet.isGrayscale, item.scanCheck != nil { log.uncheckable = true }
            store.adaptScanCheck(of: item.id, refitted: isRefitted, isGrayscale: sheet.isGrayscale)
            log.sheets.append((item.id, sheet))
        }
        let recheck = PrintAlerts.recheck(asked: printService.proposedPrinter(remembered: settings.printChoice), sheets: items.count, records: store)
        let outcome = await printService.print(stored: sheets, remembered: settings.printChoice, recheck: recheck, onSent: sent, in: window)
        if let last = outcome.sent.last { settings.printChoice = PrintChoice(printer: last.printer, paper: last.paper) }
        follow(log.sheets.compactMap { entry in entry.id.map { ($0, entry.sheet) } },
               reporting: reportOutcome(outcome, refitted: log.refitted, uncheckable: log.uncheckable))
    }

    /// Prints a sheet of the history again, exactly as it was made; it goes in the history as a new line.
    func printAgain(_ id: PrintRecord.ID, settings: AppSettings, in window: NSWindow?) async {
        guard let record = store.record(id), !isPrinting else { return }
        isPrinting = true
        store.hold(id)
        defer {
            store.release(id)
            isPrinting = false
        }
        let file: URL
        do {
            file = try store.storedSheet(id)
        } catch {
            report(error.localizedDescription, .error)
            return
        }
        guard await confirm(sheets: 1, settings: settings) else { return }
        clearStatus()
        let outcome = await printService.print(stored: [.init(file: file, title: record.title, withBorder: record.withBorder ?? false)],
                                               remembered: settings.printChoice,
                                               recheck: PrintAlerts.recheck(asked: printService.proposedPrinter(remembered: settings.printChoice), sheets: 1, records: store),
                                               in: window)
        if let last = outcome.sent.last { settings.printChoice = PrintChoice(printer: last.printer, paper: last.paper) }
        guard let sheet = outcome.printed.first else {
            reportOutcome(outcome, refitted: false)
            return
        }
        do {
            let copy = try store.duplicate(id, as: .sent, printer: sheet.printer, paper: sheet.paper, copies: sheet.copies, job: sheet.job, at: sheet.sentAt)
            let refitted = sheet.area.map { !record.isMade(for: $0) } ?? false
            store.adaptScanCheck(of: copy.id, refitted: refitted, isGrayscale: sheet.isGrayscale)
            follow([(copy.id, sheet)], reporting: reportOutcome(outcome, refitted: refitted, uncheckable: sheet.isGrayscale && record.scanCheck != nil))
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

    /// How long after it was sent a sheet of an earlier session is still looked for.
    private static let longestWait: TimeInterval = 7 * 24 * 60 * 60

    /// At launch: the sheets that were still printing when the app was closed are followed to their end, without
    /// a word in the status line, and what they used is counted right.
    @discardableResult
    func resumeFollowing(now: Date = Date(), every interval: Duration = .seconds(2)) -> [Task<Void, Never>] {
        guard !hasResumed else { return [] }
        hasResumed = true
        let left = store.records.filter(\.isOnTheWay)
        // The jobs known are kept for their sheets, before the others look for theirs by title.
        for case let job? in left.map(\.job) { PrintMonitor.reserve(job) }
        let store = self.store
        func isRecent(_ record: PrintRecord) -> Bool { now.timeIntervalSince(record.sent ?? .distantPast) < Self.longestWait }
        for record in left where !isRecent(record) { store.markEnded(record.id, .unknown) }
        // Sheets with the same title one after the other, the newest first: the printer tells its jobs apart only by title, and
        // names the newest. Each takes the newest job left: with the job of an earlier sheet, over before its own, it would ask the
        // printer too soon and be given the ending of that sheet.
        return Dictionary(grouping: left.filter(isRecent), by: \.title).values.map { group in
            let records = group.sorted { $0.date > $1.date }
            return Task {
                for record in records {
                    let sheet = PrintService.SentSheet(file: URL(fileURLWithPath: record.title), title: record.title, printer: record.printer,
                                                       paper: record.paper, sentAt: record.date, copies: record.sheetsUsed, job: record.job)
                    let result = await PrintMonitor.follow(sheet, every: interval, newestFirst: true, found: { store.setJob($0, for: record.id) }) { _ in }
                    store.markEnded(record.id, result)
                }
            }
        }
    }

    /// Follows the sheets until each is printed or cannot be followed, recording how each ended.
    /// A new print does not stop following the sheets of an earlier one: each batch is followed to
    /// its end, and only the newest one speaks in the status line.
    private func follow(_ sheets: [(PrintRecord.ID, PrintService.SentSheet)], reporting messages: PrintReport) {
        guard !sheets.isEmpty else { return }
        followRun += 1
        let run = followRun
        let store = self.store
        Task { [weak self] in
            var notPrinted: [String] = []
            var unfollowed = 0
            var unconfirmed: [Int] = []
            for (index, (id, sheet)) in sheets.enumerated() {
                let result = await PrintMonitor.follow(sheet, found: { store.setJob($0, for: id) }) { progress in
                    guard self?.followRun == run, let message = messages.following(index, progress) else { return }
                    self?.report(message)
                }
                store.markEnded(id, result)
                switch result {
                case .completed:
                    break
                case .unconfirmed:
                    unconfirmed.append(index)
                case .failed(let reason):
                    notPrinted.append(messages.notPrinted(index, reason: reason))
                case .connecting, .printing, .unknown:
                    // Cannot be followed: the history says "sent". The next sheets are still followed.
                    unfollowed += 1
                }
            }
            guard let self, self.followRun == run else { return }
            self.report(messages.finished(notPrinted: notPrinted, unfollowed: unfollowed, unconfirmed: unconfirmed))
        }
    }

    // MARK: Messages

    private func confirm(sheets: Int, settings: AppSettings) async -> Bool {
        let printer = printService.proposedPrinter(remembered: settings.printChoice)
        // A printer that does not answer is waited for: not in silence, nor under the message of an earlier print.
        if !settings.hidePrintNotice { report(tr("Reading the printer's setting…"), .progress) }
        guard await PrintAlerts.confirmNotice(settings: settings, printer: printer, reader: printerSettings) else {
            report(tr("Printing cancelled."), .info)
            return false
        }
        report(tr("Checking the printer…"), .progress)
        if let problem = await PrintAlerts.problems(printer: printer, paper: settings.printChoice.paper, sheets: sheets,
                                                    supplies: store.supplies, reader: printerSettings),
           !PrintAlerts.confirmPrinting(despite: problem) {
            report(tr("Printing cancelled."), .info)
            return false
        }
        clearStatus()
        return true
    }

    /// Says how the sheets went to the printer; what it returns speaks for them until the last is out.
    /// A sheet fitted into another paper than its own says so, whichever paper it was made for.
    @discardableResult
    private func reportOutcome(_ outcome: PrintService.Outcome, refitted: Bool, uncheckable: Bool = false) -> PrintReport {
        let messages = PrintReport(outcome, warnings: [
            refitted ? tr("The paper chosen is not the one the sheet was made for: the whole sheet was fitted into it.") : nil,
            outcome.scalingWarning,
            uncheckable ? PrintAlerts.noColoursToCheck : nil,
        ])
        report(messages.sent)
        return messages
    }

    private func clearStatus() {
        status = nil
        statusKind = .info
    }

    private func report(_ message: PrintReport.Message) { report(message.text, message.kind) }

    private func report(_ text: String, _ kind: MessageKind) {
        status = text
        statusKind = kind
    }
}
