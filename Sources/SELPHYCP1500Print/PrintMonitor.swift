import Foundation

/// Follows a sheet from the print system to the end of printing, by reading the state of its job
/// and of the printer (PrintQueue). The SELPHY takes about a minute per Postcard.
enum PrintMonitor {
    enum Progress: Equatable, Sendable {
        /// Waiting for or being printed; the explanation of anything the user must do.
        case printing(String?)
        case completed
        case failed(String)
        /// The state of the job cannot be read (the print system could not be asked, or no job
        /// with that title showed up): only the user can tell whether the sheet came out.
        case unknown
    }

    /// Before printing: a sentence about what stops `printer` from printing now, nil when nothing
    /// does (or when the print system cannot be asked).
    static func problemBeforePrinting(_ printer: String) async -> String? {
        let status = await Task.detached(priority: .userInitiated) { PrintQueue.status(of: printer) }.value
        guard let answer = status, let status = answer else { return nil }
        if status.accepting == false {
            return trf("The printer %@ does not accept jobs at the moment: check it in System Settings > Printers & Scanners.", printer)
        }
        if status.isPaused || status.state == .stopped {
            return PrintQueue.explanation(of: status.reasons + ["paused"])
        }
        return PrintQueue.explanation(of: status.reasons)
    }

    /// Follows the sheet until it is printed, fails or cannot be followed; `update` receives every
    /// change while it prints. Stops (`.unknown`) when the task is cancelled.
    @MainActor
    static func follow(_ sheet: PrintService.SentSheet, every interval: Duration = .seconds(2),
                       update: (Progress) -> Void) async -> Progress {
        let printer = sheet.printer
        let status = await Task.detached { PrintQueue.status(of: printer) }.value
        guard let found = status, let queue = found?.queue else { return .unknown }
        var last: Progress?
        var missing = 0
        while !Task.isCancelled {
            let title = sheet.title, sent = sheet.sentAt
            let lookup = await Task.detached { PrintQueue.job(titled: title, on: queue, sentAt: sent) }.value
            guard let lookup else { return .unknown }
            guard let job = lookup else {
                // The job appears once the sheet has been spooled; give up after half a minute.
                missing += 1
                if Double(missing) * interval.seconds > 30 { return .unknown }
                try? await Task.sleep(for: interval)
                continue
            }
            switch job.state {
            case .completed:
                return .completed
            case .cancelled:
                return .failed(tr("The job was cancelled."))
            case .aborted:
                let reasons = await Task.detached { PrintQueue.status(of: queue) }.value??.reasons ?? []
                return .failed(PrintQueue.explanation(of: reasons) ?? tr("The print system stopped the job."))
            case .pending, .held, .processing, .stopped, .unknown:
                let printerStatus = await Task.detached { PrintQueue.status(of: queue) }.value
                var reasons = printerStatus??.reasons ?? []
                if job.state == .stopped || printerStatus??.isPaused == true { reasons.append("paused") }
                let progress = Progress.printing(PrintQueue.explanation(of: reasons))
                if progress != last { update(progress); last = progress }
            }
            try? await Task.sleep(for: interval)
        }
        return .unknown
    }
}

private extension Duration {
    var seconds: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
