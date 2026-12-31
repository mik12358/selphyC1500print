import CPrintQueue
import Foundation

/// The SELPHY asked directly, over the network, about a sheet that the print system says is done. macOS
/// calls "completed" also a job cancelled on the printer, or lost when it was switched off half way (tried
/// with a simulated printer, 2026-12-27). Everything here only asks: nothing is printed or changed.
struct PrinterWitness: Sendable {
    /// How the printer says a job ended.
    enum Ending: Equatable, Sendable { case printed, cancelled, stopped }

    struct Finished: Equatable, Sendable {
        /// The printer's own number for the job.
        var job: Int
        var ending: Ending
        /// The printer says when it finished, and it was after the sheet was sent: it can only be the sheet's.
        var isTimed = false
    }

    /// What the printer says of itself now (over CPNP, which goes on answering while an AirPrint sheet prints); nil: no answer.
    var state: @Sendable () async -> CPNP.Status?
    /// How the newest job with that title finished since `sent` ended, except those given; nil when the printer does not say.
    var finished: @Sendable (_ title: String, _ sent: Date, _ excluded: Set<Int>) async -> Finished?

    init(state: @escaping @Sendable () async -> CPNP.Status?,
         finished: @escaping @Sendable (_ title: String, _ sent: Date, _ excluded: Set<Int>) async -> Finished?) {
        self.state = state
        self.finished = finished
    }

    /// Whether the printer answers now.
    func answers() async -> Bool { await state() != nil }

    /// For a queue that reaches its printer over the network; nil over USB.
    init?(deviceURI: String) {
        guard let address = PrinterAddress(deviceURI: deviceURI), address != .usb else { return nil }
        self.init(state: {
            await Self.offTheMainThread { address.resolvedHost().flatMap { CPNP.ask($0) } }
        }, finished: { title, sent, excluded in
            await Self.offTheMainThread { Endpoint(deviceURI: deviceURI)?.finished(title, since: sent, excluding: excluded) }
        })
    }

    /// Where the printer takes IPP requests.
    struct Endpoint: Equatable, Sendable {
        var host: String
        var port: Int
        var path: String
        var isEncrypted: Bool

        /// Looks a Bonjour name up: blocks. nil when the queue does not speak IPP, or the printer is not found.
        init?(deviceURI: String) {
            guard let address = PrinterAddress(deviceURI: deviceURI) else { return nil }
            switch address {
            case .usb:
                return nil
            case .host(let host):
                guard let scheme = deviceURI.range(of: "://").map({ deviceURI[..<$0.lowerBound].lowercased() }),
                      ["ipp", "ipps"].contains(scheme) else { return nil }
                let parts = URLComponents(string: deviceURI)
                self.host = host
                port = parts?.port ?? 631
                path = parts.map(\.path).flatMap { $0.isEmpty ? nil : $0 } ?? "/ipp/print"
                isEncrypted = scheme == "ipps"
            case .service(_, let type, _):
                guard ["_ipp._tcp", "_ipps._tcp"].contains(type), let found = address.resolved() else { return nil }
                host = found.host
                port = found.port ?? 631
                // Where every AirPrint printer listens, the SELPHY too.
                path = "/ipp/print"
                isEncrypted = type == "_ipps._tcp"
            }
        }

        /// See `PrinterWitness.finished`. Blocks.
        func finished(_ title: String, since sent: Date, excluding excluded: Set<Int>) -> Finished? {
            let known = excluded.map { Int32(clamping: $0) }
            var job: Int32 = 0, state: Int32 = 0, ago: Int32 = -1
            // A few seconds more: the two clocks count whole seconds, and the answer takes time.
            let longest = Int32(clamping: Int(max(0, Date().timeIntervalSince(sent)).rounded(.up)) + 5)
            guard selphy_printer_finished_job(host, Int32(clamping: port), isEncrypted ? 1 : 0, path, title, known, Int32(known.count),
                                              longest, 4000, &job, &state, &ago) == 1 else { return nil }
            let ending: Ending? = switch state {
            case 7: .cancelled
            case 8: .stopped
            case 9: .printed
            default: nil
            }
            return ending.map { Finished(job: Int(job), ending: $0, isTimed: ago >= 0) }
        }
    }

    /// Everything here waits for others (Bonjour, the printer): on a queue of its own, not on the threads the app computes with.
    private static let queue = DispatchQueue(label: "printer-witness", qos: .utility, attributes: .concurrent)

    private static func offTheMainThread<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in queue.async { continuation.resume(returning: work()) } }
    }
}
