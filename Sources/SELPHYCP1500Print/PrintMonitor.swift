import Foundation

/// Follows a sheet from the print system to the end of printing, by reading the state of its job
/// and of the printer (PrintQueue). The SELPHY takes about a minute per Postcard.
enum PrintMonitor {
    enum Progress: Equatable, Sendable {
        /// The printer does not answer yet: nothing to worry about, unless it lasts (ConnectionWatch).
        case connecting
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
        // A connection being made for another job is no problem to report.
        return PrintQueue.explanation(of: status.reasons.filter { !PrintQueue.isConnecting($0) })
    }

    /// Tells a printer that is being reached from one that cannot be: the reasons are the same, only
    /// their duration differs. Anything else the user must do (paper, ink) is said at once.
    struct ConnectionWatch {
        /// How long the printer may not answer before it is called a problem.
        static let patience: Duration = .seconds(30)
        private var unreachableSince: ContinuousClock.Instant?

        mutating func progress(for reasons: [String], at now: ContinuousClock.Instant) -> Progress {
            guard reasons.contains(where: PrintQueue.isUnreachable) else {
                unreachableSince = nil
                return .printing(PrintQueue.explanation(of: reasons))
            }
            let since = unreachableSince ?? now
            unreachableSince = since
            if since.duration(to: now) >= Self.patience { return .printing(PrintQueue.explanation(of: reasons)) }
            let other = PrintQueue.explanation(of: reasons.filter { !PrintQueue.isUnreachable($0) })
            return other.map { .printing($0) } ?? .connecting
        }
    }

    /// The jobs already followed for a sheet, by queue, so that two sheets with the same title
    /// never follow the same job.
    @MainActor private static var takenJobs: [String: Set<Int>] = [:]

    /// Follows the sheet until it is printed, fails or cannot be followed; `update` receives every
    /// change while it prints. Stops (`.unknown`) when the task is cancelled.
    @MainActor
    static func follow(_ sheet: PrintService.SentSheet, every interval: Duration = .seconds(2),
                       update: (Progress) -> Void) async -> Progress {
        let printer = sheet.printer
        let status = await Task.detached { PrintQueue.status(of: printer) }.value
        guard let found = status, let queue = found?.queue else { return .unknown }
        var last: Progress?
        var connection = ConnectionWatch()
        var missing = 0
        // The job, once found, is followed by its id and taken: no other sheet follows it.
        // That of a borderless sheet is known from the start.
        var jobID = sheet.job
        if let jobID { takenJobs[queue, default: []].insert(jobID) }
        while !Task.isCancelled {
            let title = sheet.title, sent = sheet.sentAt
            let lookup: PrintQueue.Job??
            if let jobID {
                lookup = await Task.detached { PrintQueue.job(id: jobID, on: queue) }.value
            } else {
                let taken = takenJobs[queue, default: []]
                lookup = await Task.detached { PrintQueue.job(titled: title, on: queue, sentAt: sent, excluding: taken) }.value
                // Another sheet may have taken it while the list was read: read again.
                if let found = lookup.flatMap({ $0 }), takenJobs[queue, default: []].contains(found.id) { continue }
            }
            guard let lookup else { return .unknown }
            guard let job = lookup else {
                // A job followed by its id that is no longer listed: the print system let go of it.
                if jobID != nil { return .unknown }
                // The job appears once the sheet has been spooled; give up after half a minute.
                missing += 1
                if Double(missing) * interval.seconds > 30 { return .unknown }
                try? await Task.sleep(for: interval)
                continue
            }
            if jobID == nil {
                jobID = job.id
                takenJobs[queue, default: []].insert(job.id)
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
                let progress = connection.progress(for: reasons, at: .now)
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
