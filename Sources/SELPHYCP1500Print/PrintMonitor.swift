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
        /// The print system says it is done, but the printer needed something, or stopped answering, and does
        /// not say that the sheet came out: only the user can tell.
        case unconfirmed
        /// The state of the job cannot be read (the print system could not be asked, or no job
        /// with that title showed up): only the user can tell whether the sheet came out.
        case unknown
    }

    /// Told of everything a printer says of itself while the app checks or follows a print (PaperReload).
    @MainActor static var heard: (@MainActor @Sendable (CPNP.Status, String) -> Void)?

    /// Before printing: a sentence about what stops `printer` from printing now, nil when nothing
    /// does (or when the print system cannot be asked). A SELPHY on the network is asked itself: `onPostcard`, the print
    /// is for the Postcard; `isSilent`, it has just been asked in vain.
    static func problemBeforePrinting(_ printer: String, onPostcard: Bool = false, isSilent: Bool = false) async -> String? {
        let status = await Task.detached(priority: .userInitiated) { PrintQueue.status(of: printer) }.value
        guard let status = status.flatMap({ $0 }) else { return nil }
        guard !isSilent, isSELPHY(status, name: printer), let witness = PrinterWitness(deviceURI: status.deviceURI) else {
            return problem(in: status, of: printer)
        }
        let answer = await confirmed(witness, onPostcard: onPostcard) { said in await heard?(said, printer) }
        return problem(in: status, of: printer, heard: answer, onPostcard: onPostcard)
    }

    /// What the printer says, asked again after a moment when it is not ready: a printer just woken up, or a cassette being
    /// put in, must not raise a false alarm. `noting` is told of both answers: a cassette put back in between was out.
    static func confirmed(_ witness: PrinterWitness, onPostcard: Bool, after wait: Duration = .seconds(1),
                          noting: @Sendable (CPNP.Status) async -> Void = { _ in }) async -> CPNP.Status? {
        guard let first = await witness.state() else { return nil }
        await noting(first)
        guard first.problemBeforePrinting(onPostcard: onPostcard) != nil else { return first }
        try? await Task.sleep(for: wait)
        guard let second = await witness.state() else { return first }
        await noting(second)
        return second
    }

    private static func isSELPHY(_ status: PrintQueue.Status, name: String) -> Bool {
        PrinterSetup.namesSELPHY(name) || PrinterSetup.namesSELPHY(status.makeAndModel)
    }

    /// The same for a state already read. What the queue says of a printer that does not answer is left out: it is
    /// what the Mac remembers of the last job, true or not now, and the printer is not asked. The sheet is sent, and
    /// `ConnectionWatch` tells whether the printer is there. `heard`: the printer's own answer; then nothing the queue
    /// remembers about paper, ink and covers counts.
    static func problem(in status: PrintQueue.Status, of printer: String, heard: CPNP.Status? = nil, onPostcard: Bool = false) -> String? {
        if status.accepting == false {
            return trf("The printer %@ does not accept jobs at the moment: check it in System Settings > Printers & Scanners.", printer)
        }
        let paused = status.isPaused ? ["paused"] : []
        if let heard { return PrintQueue.explanation(of: paused, problem: heard.problemBeforePrinting(onPostcard: onPostcard)) }
        return PrintQueue.explanation(of: status.reasons.filter { !PrintQueue.isUnreachable($0) } + paused)
    }

    /// Tells a printer that is being reached from one that cannot be: the reasons are the same, only
    /// their duration differs. Anything else the user must do (paper, ink) is said at once.
    struct ConnectionWatch {
        /// How long the printer may not answer before it is called a problem.
        static let patience: Duration = .seconds(30)
        private var unreachableSince: ContinuousClock.Instant?

        /// `answers`: the printer itself has just answered (PrinterWitness). Then it is there, whatever the print
        /// system still says, and at most the connection for the sheet is being made. `problem`: what it said stops it.
        mutating func progress(for reasons: [String], answers: Bool = false, problem: CPNP.Problem? = nil, at now: ContinuousClock.Instant) -> Progress {
            guard reasons.contains(where: PrintQueue.isUnreachable) else {
                unreachableSince = nil
                return .printing(PrintQueue.explanation(of: reasons, problem: problem))
            }
            let other = PrintQueue.explanation(of: reasons.filter { !PrintQueue.isUnreachable($0) }, problem: problem)
            if answers {
                unreachableSince = nil
                return other == nil && reasons.contains(where: PrintQueue.isConnecting) ? .connecting : .printing(other)
            }
            let since = unreachableSince ?? now
            unreachableSince = since
            if since.duration(to: now) >= Self.patience { return .printing(PrintQueue.explanation(of: reasons)) }
            return other.map { .printing($0) } ?? .connecting
        }
    }

    /// What is known about a sheet besides the state of its job, to believe the print system or not when it
    /// says "completed".
    struct Evidence: Equatable {
        /// A sheet takes most of a minute: one cannot have come out so soon after the printer still needed something.
        static let shortest: Duration = .seconds(15)
        /// Questions in a row left without an answer that make a printer silent (one alone means nothing).
        static let missesToBeSilent = 2

        private(set) var hasAnswered = false
        private(set) var misses = 0
        private(set) var wentSilent = false
        private var lastNeed: ContinuousClock.Instant?

        /// Only a printer that has answered during this print can go silent: over USB, or with the network
        /// permission refused, it never answers and nothing follows from it.
        var isSilent: Bool { hasAnswered && misses >= Self.missesToBeSilent }

        /// Whether it answered the last question.
        var isAnswering: Bool { hasAnswered && misses == 0 }

        mutating func note(answered: Bool) {
            hasAnswered = hasAnswered || answered
            misses = answered ? 0 : misses + 1
            wentSilent = wentSilent || isSilent
        }

        /// What the printer reports while the sheet prints: paper, ink, a cover.
        mutating func note(reasons: [String], at now: ContinuousClock.Instant) {
            if PrintQueue.explanation(of: reasons.filter { $0 != "paused" && !PrintQueue.isUnreachable($0) }) != nil { lastNeed = now }
        }

        /// How the sheet ended, `printer` being the printer's own word (nil: it does not say).
        /// `isTimed`: and says that it finished after the sheet was sent, so a silence in between was only the network's.
        func ending(printer: PrinterWitness.Ending?, isTimed: Bool = false, at now: ContinuousClock.Instant) -> Progress {
            switch printer {
            case .cancelled: return .failed(tr("The job was cancelled on the printer."))
            case .stopped: return .failed(tr("The printer stopped the job."))
            case .printed where !wentSilent || isTimed: return .completed
            case .printed, nil: break
            }
            if wentSilent { return .unconfirmed }
            if let lastNeed, lastNeed.duration(to: now) < Self.shortest { return .unconfirmed }
            return .completed
        }
    }

    /// What the printer says stops the sheet being followed. A picture it could not read, already said at the first
    /// answer, was an earlier one: it counts only once the printer has said something else.
    struct ProblemWatch: Equatable {
        private(set) var problem: CPNP.Problem?
        private var isEarlier = true

        mutating func note(_ said: CPNP.Problem?) {
            if said != .pictureUnreadable { isEarlier = false }
            problem = isEarlier ? nil : said
        }
    }

    /// Asks the printer again and again whether it is there, and what stops it, while a sheet prints.
    @MainActor
    private final class Presence {
        var evidence = Evidence()
        /// The print system reports something the user must do.
        var isNeedy = false
        /// What stops the printer, by its own last word; nil also when it no longer answers.
        var problem: CPNP.Problem? { evidence.isAnswering ? said.problem : nil }
        private var said = ProblemWatch()
        private var task: Task<Void, Never>?

        /// While something is wrong the user is at the printer: it is asked more often, so that the message goes as soon as it is
        /// put right. Those further questions, unanswered, are not held against the printer: what makes it silent stays as it was.
        func watch(_ witness: PrinterWitness, of printer: String, every interval: Duration) {
            task = Task { [weak self] in
                var regular = ContinuousClock.now
                while !Task.isCancelled {
                    let isRegular = ContinuousClock.now >= regular
                    if isRegular || self?.isInNeed == true {
                        let state = await witness.state()
                        guard !Task.isCancelled, let self else { return }
                        if state != nil || isRegular { self.evidence.note(answered: state != nil) }
                        if let state {
                            self.said.note(state.problem)
                            PrintMonitor.heard?(state, printer)
                        }
                        if isRegular { regular = .now + interval }
                    }
                    try? await Task.sleep(for: min(.seconds(2), max(.milliseconds(10), ContinuousClock.now.duration(to: regular))))
                }
            }
        }

        private var isInNeed: Bool { isNeedy || problem != nil }

        func stop() { task?.cancel() }
    }

    /// The jobs already followed for a sheet, so that two sheets with the same title never follow
    /// the same one (the print system numbers its jobs across all the queues).
    @MainActor private static var takenJobs: Set<Int> = []
    /// The same for the printer's own numbers, by queue.
    @MainActor private static var takenEndings: [String: Set<Int>] = [:]

    /// Keeps a job for the sheet it is known to belong to, before others look for theirs by title.
    @MainActor static func reserve(_ job: Int) { takenJobs.insert(job) }

    /// Whether `job`, found by the number kept with a sheet, can be the sheet's: the print system starts
    /// counting again when it is reset.
    static func isJob(_ job: PrintQueue.Job, sentAt sent: Date) -> Bool {
        job.created >= sent.addingTimeInterval(-5) && job.created <= sent.addingTimeInterval(24 * 60 * 60)
    }

    /// Follows the sheet until it is printed, fails or cannot be followed; `update` receives every
    /// change while it prints, `found` the id of its job when it was not known. Stops (`.unknown`) when the
    /// task is cancelled. `witness`: the printer to ask besides the print system (nil: that of the queue, if
    /// it is a SELPHY on the network). `patience`: how long a printer that has gone silent is waited for, at the end, before
    /// its sheet is called not confirmed. `newestFirst`: of the jobs with its title it takes the newest, not the oldest.
    @MainActor
    static func follow(_ sheet: PrintService.SentSheet, every interval: Duration = .seconds(2), asking: Duration = .seconds(10), patience: Duration = .seconds(45),
                       witness given: PrinterWitness? = nil, newestFirst: Bool = false, found: (Int) -> Void = { _ in },
                       update: (Progress) -> Void) async -> Progress {
        let printer = sheet.printer
        // Known from the start, for a borderless sheet: kept before anything else is waited for.
        if let job = sheet.job { reserve(job) }
        let status = await Task.detached { PrintQueue.status(of: printer) }.value
        guard let answer = status, let queueStatus = answer else { return .unknown }
        let queue = queueStatus.queue
        let isSELPHY = isSELPHY(queueStatus, name: printer)
        let witness = given ?? (isSELPHY ? PrinterWitness(deviceURI: queueStatus.deviceURI) : nil)
        let presence = Presence()
        if let witness { presence.watch(witness, of: printer, every: asking) }
        defer { presence.stop() }
        var last: Progress?
        var connection = ConnectionWatch()
        var missing = 0
        // The job, once found, is followed by its id and taken: no other sheet follows it.
        var jobID = sheet.job
        while !Task.isCancelled {
            let title = sheet.title, sent = sheet.sentAt
            let lookup: PrintQueue.Job??
            if let jobID {
                lookup = await Task.detached { PrintQueue.job(id: jobID, on: queue) }.value
            } else {
                let taken = takenJobs
                lookup = await Task.detached { PrintQueue.job(titled: title, on: queue, sentAt: sent, excluding: taken, newest: newestFirst) }.value
                // Another sheet may have taken it while the list was read: read again.
                if let job = lookup.flatMap({ $0 }), takenJobs.contains(job.id) { continue }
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
                reserve(job.id)
                found(job.id)
            } else if !isJob(job, sentAt: sent) {
                return .unknown
            }
            switch job.state {
            case .completed:
                // Another printer's word is not in doubt: its warnings may be about a tray not used.
                guard isSELPHY else { return .completed }
                let now = ContinuousClock.now
                guard let witness else { return presence.evidence.ending(printer: nil, at: now) }
                presence.stop()
                func ask() async -> PrinterWitness.Finished? {
                    while let found = await witness.finished(title, sent, takenEndings[queue, default: []]) {
                        // Unless another sheet with the same title has taken it meanwhile.
                        if takenEndings[queue, default: []].insert(found.job).inserted { return found }
                    }
                    return nil
                }
                var ending = await ask()
                // The printer may list the job a moment later, or be out of reach just now: a good sheet must not pass
                // for a lost one. One that never answers (USB, no permission) is not waited for.
                var unlisted = 0
                if ending == nil, !presence.evidence.hasAnswered, presence.evidence.misses == 0 {
                    // Already over when it began to be followed, as at launch: whether the printer is there is not known yet.
                    presence.evidence.note(answered: await witness.answers())
                }
                while ending == nil, presence.evidence.hasAnswered, !Task.isCancelled {
                    if await witness.answers() {
                        presence.evidence.note(answered: true)
                        unlisted += 1
                        if unlisted > 3 { break }
                    } else {
                        presence.evidence.note(answered: false)
                        if now.duration(to: .now) >= patience {
                            // The question was repeated for some seconds: it has gone.
                            while !presence.evidence.isSilent { presence.evidence.note(answered: false) }
                            break
                        }
                        if presence.evidence.isSilent {
                            let progress = connection.progress(for: ["offline"], at: .now)
                            if progress != last { update(progress); last = progress }
                        }
                    }
                    try? await Task.sleep(for: .seconds(2))
                    ending = await ask()
                }
                if Task.isCancelled { return .unknown }
                return presence.evidence.ending(printer: ending?.ending, isTimed: ending?.isTimed ?? false, at: now)
            case .cancelled:
                return .failed(tr("The job was cancelled."))
            case .aborted:
                let reasons = await Task.detached { PrintQueue.status(of: queue) }.value??.reasons ?? []
                return .failed(PrintQueue.explanation(of: reasons, problem: presence.problem) ?? tr("The print system stopped the job."))
            case .pending, .held, .processing, .stopped, .unknown:
                let printerStatus = await Task.detached { PrintQueue.status(of: queue) }.value
                var reasons = printerStatus??.reasons ?? []
                if isSELPHY { presence.evidence.note(reasons: reasons, at: .now) }
                // While the printer is off the print system may give no reason at all.
                if presence.evidence.isSilent { reasons.append("offline") }
                if job.state == .stopped || printerStatus??.isPaused == true { reasons.append("paused") }
                presence.isNeedy = PrintQueue.explanation(of: reasons.filter { $0 != "paused" && !PrintQueue.isUnreachable($0) }) != nil
                let progress = connection.progress(for: reasons, answers: presence.evidence.isAnswering, problem: presence.problem, at: .now)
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
