import CPrintQueue
import Foundation

/// The state of a printer queue and of the user's print jobs, read from the local print system
/// (CUPS), and the way to it for a borderless sheet (`BorderlessJob`). When the print system cannot be
/// asked (nil results), printing still works: only the checks before and after sending are skipped.
enum PrintQueue {
    struct Status: Equatable, Sendable {
        enum State: Equatable, Sendable { case idle, processing, stopped, unknown }
        var queue: String
        var state: State
        var accepting: Bool?
        /// IPP printer-state-reasons, without "none".
        var reasons: [String]
        var makeAndModel: String
        /// Where the queue sends its jobs (see `PrinterAddress`).
        var deviceURI = ""
        /// The supplies the queue reports (marker-names, marker-levels), if any.
        var markers: [Marker] = []

        var isPaused: Bool { state == .stopped || reasons.contains("paused") }
    }

    /// A supply as the printer reports it over IPP (an ink cassette, a ribbon, the paper).
    struct Marker: Equatable, Sendable {
        var name: String
        /// Percent left, 0...100; nil when the printer gives no level.
        var level: Int?
        /// IPP -3: the printer only says that some is left.
        var someLeft: Bool
    }

    struct Job: Equatable, Sendable {
        enum State: Equatable, Sendable {
            case pending, held, processing, stopped, cancelled, aborted, completed, unknown
            var isFinished: Bool { self == .cancelled || self == .aborted || self == .completed }
        }
        var id: Int
        var state: State
        var title: String
        var created: Date
    }

    /// nil: the print system could not be asked. `.some(nil)`: there is no such queue.
    static func status(of printer: String) -> Status?? {
        var info = selphy_queue_info()
        guard selphy_queue_status(printer, &info) == 1 else { return nil }
        guard info.found == 1 else { return .some(nil) }
        let state: Status.State = switch info.state {
        case 3: .idle
        case 4: .processing
        case 5: .stopped
        default: .unknown
        }
        return Status(queue: text(info.queue), state: state,
                      accepting: info.accepting < 0 ? nil : info.accepting == 1,
                      reasons: reasons(text(info.reasons)), makeAndModel: text(info.make_and_model),
                      deviceURI: text(info.device_uri),
                      markers: markers(names: text(info.marker_names), levels: text(info.marker_levels)))
    }

    /// Sends a JPEG to a printer's queue as it is, for `paper` (a PPD name); returns the id of its job.
    static func send(jpeg: Data, title: String, to printer: String, paper: String, copies: Int, grayscale: Bool = false) throws -> Int {
        var problem = [CChar](repeating: 0, count: 512)
        let job = jpeg.withUnsafeBytes {
            selphy_queue_print_jpeg(printer, $0.baseAddress, $0.count, title, paper, Int32(clamping: copies),
                                    grayscale ? 1 : 0, &problem, problem.count)
        }
        guard job > 0 else {
            // The print system has no error to give for a queue removed since it was chosen.
            if case .some(.none) = status(of: printer) { throw PrintService.PrintError.noQueue(printer) }
            throw PrintService.PrintError.notSent(String(decoding: problem.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self))
        }
        return Int(job)
    }

    /// The user's jobs on a queue, newest first; nil when the print system could not be asked.
    static func jobs(on queue: String, activeOnly: Bool = false) -> [Job]? {
        var buffer = [selphy_job_info](repeating: selphy_job_info(), count: 200)
        let count = buffer.withUnsafeMutableBufferPointer {
            activeOnly ? selphy_queue_active_jobs(queue, $0.baseAddress, Int32($0.count))
                       : selphy_queue_jobs(queue, $0.baseAddress, Int32($0.count))
        }
        guard count >= 0 else { return nil }
        return buffer.prefix(Int(count)).map { job in
            let state: Job.State = switch job.state {
            case 3: .pending
            case 4: .held
            case 5: .processing
            case 6: .stopped
            case 7: .cancelled
            case 8: .aborted
            case 9: .completed
            default: .unknown
            }
            return Job(id: Int(job.id), state: state, title: text(job.title),
                       created: Date(timeIntervalSince1970: TimeInterval(job.creation_time)))
        }
        .sorted { $0.id > $1.id }
    }

    /// The job made by printing `title` at `sent`: the oldest job with that title, not older than
    /// the sending, that no other sheet has taken (`taken`: job ids). Two sheets with the same
    /// title (the same photo printed twice, a sheet printed again) each get their own job.
    /// The whole history is read here (a job that already finished must be found too), but only
    /// until the sheet's job is found: from then on it is followed by id (`job(id:on:)`).
    static func job(titled title: String, on queue: String, sentAt sent: Date, excluding taken: Set<Int> = [], newest: Bool = false) -> Job?? {
        guard let jobs = jobs(on: queue) else { return nil }
        return .some(matchingJob(in: jobs, titled: title, sentAt: sent, excluding: taken, newest: newest))
    }

    /// The job with id `id`; `.some(nil)`: it is no longer listed. Looked for among the jobs not
    /// finished first; the whole history is read only once it has finished.
    static func job(id: Int, on queue: String) -> Job?? {
        job(id: id, active: jobs(on: queue, activeOnly: true), all: { jobs(on: queue) })
    }

    /// See `job(id:on:)`: `all` is asked only when the job is not among the `active` ones.
    static func job(id: Int, active: [Job]?, all: () -> [Job]?) -> Job?? {
        if let found = active?.first(where: { $0.id == id }) { return .some(found) }
        guard let jobs = all() else { return nil }
        return .some(jobs.first { $0.id == id })
    }

    /// See `job(titled:on:sentAt:excluding:)`.
    static func matchingJob(in jobs: [Job], titled title: String, sentAt sent: Date, excluding taken: Set<Int>, newest: Bool = false) -> Job? {
        let matching = jobs.filter { $0.title == title && $0.created >= sent.addingTimeInterval(-5) && !taken.contains($0.id) }
        return newest ? matching.max { $0.id < $1.id } : matching.min { $0.id < $1.id }
    }

    /// Pairs marker-names with marker-levels (both comma-separated, in the same order).
    static func markers(names: String, levels: String) -> [Marker] {
        let nameList = names.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let levelList = levels.split(separator: ",", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        return nameList.enumerated().compactMap { index, name in
            guard !name.isEmpty else { return nil }
            let raw = index < levelList.count ? levelList[index] : nil
            let level = raw.flatMap { (0...100).contains($0) ? $0 : nil }
            return Marker(name: name, level: level, someLeft: raw == -3)
        }
    }

    /// Splits printer-state-reasons; "none" means no reason.
    static func reasons(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "none" }
    }

    /// Whether a reason says that the printer does not answer. Over Wi-Fi these show up for a few
    /// seconds in most prints, while the print system connects or the SELPHY wakes up.
    static func isUnreachable(_ reason: String) -> Bool {
        isConnecting(reason) || ["offline", "timed-out", "shutdown"].contains(base(of: reason))
    }

    /// Whether a reason says that the print system is making the connection right now.
    static func isConnecting(_ reason: String) -> Bool { base(of: reason) == "connecting-to-device" }

    /// A reason without the severity IPP adds to it ("media-empty-error").
    private static func base(of reason: String) -> String {
        for suffix in ["-error", "-warning", "-report"] where reason.hasSuffix(suffix) { return String(reason.dropLast(suffix.count)) }
        return reason
    }

    /// The same with what the printer itself says stops it (CPNP). Its word is the exact one, and takes the place of
    /// every reason about paper, ink and covers: the same problem is never said twice.
    static func explanation(of reasons: [String], problem: CPNP.Problem?) -> String? {
        guard let problem else { return explanation(of: reasons) }
        // A code not known here says less than the print system may.
        if problem == .other, explanation(of: reasons.filter { !isUnreachable($0) && $0 != "paused" }) != nil { return explanation(of: reasons) }
        let rest = explanation(of: reasons.filter { isUnreachable($0) || $0 == "paused" })
        return [problem.explanation, rest].compactMap { $0 }.joined(separator: " ")
    }

    /// A sentence for the reasons a user can act on; nil when none of them matters.
    static func explanation(of reasons: [String]) -> String? {
        var sentences: [String] = []
        var hasUnknownError = false
        func add(_ sentence: String) { if !sentences.contains(sentence) { sentences.append(sentence) } }
        for reason in reasons {
            if isUnreachable(reason) {
                add(tr("The printer cannot be reached: check that it is on, awake and on the same network as the Mac."))
                continue
            }
            switch base(of: reason) {
            case "paused":
                add(tr("The printer's queue is paused: open it in System Settings > Printers & Scanners and resume it."))
            case "media-empty", "media-needed":
                add(tr("No paper: put paper in the cassette."))
            case "input-tray-missing":
                add(tr("The paper cassette is missing: put it back."))
            case "media-jam":
                add(tr("Paper jam: follow the instructions on the printer's screen."))
            case "marker-supply-empty", "marker-supply-missing", "toner-empty":
                add(tr("The ink cassette is used up or missing."))
            case "media-size-mismatch", "media-type-mismatch", "media-mismatch":
                add(tr("The paper or ink cassette in the printer does not match the paper size chosen."))
            case "door-open", "cover-open", "interlock-open":
                add(tr("A cover of the printer is open."))
            default:
                // Not one known here, but it stops the printer ("other-error"). Those of the print system itself are no use to the user.
                if reason.hasSuffix("-error"), !reason.hasPrefix("cups-"), !reason.hasPrefix("com.apple.") { hasUnknownError = true }
            }
        }
        if hasUnknownError, sentences.isEmpty { add(tr("The printer reports a problem: look at its screen.")) }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    private static func text<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
