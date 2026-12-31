import AppKit
import Observation

/// What the SELPHY says of itself, first of all the settings chosen in its own menu (Image Optimize, Print Finish), read over the network
/// for whoever shows them: the inspector, the notice before printing, the validation assistant. They can
/// only be read. Printing never depends on it: when the printer does not answer they are "not available".
@MainActor
@Observable
final class PrinterSettingsReader {
    enum State: Equatable, Sendable {
        /// Not read yet, or too long ago to be shown as the present setting.
        case checking
        case read(CPNP.Status, printer: String)
        case unavailable(Reason)
    }

    enum Reason: Equatable, Sendable { case noPrinter, usb, noAnswer }

    /// Asks the queue with that name; nil when it is not a SELPHY's, or does not exist.
    typealias Question = @Sendable (String) async -> State?

    private(set) var state: State = .checking
    /// Told of every answer (PaperReload).
    @ObservationIgnored var heard: ((CPNP.Status, String) -> Void)?
    /// How often the settings are read again while they are shown.
    static let interval: Duration = .seconds(10)

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let printers: @MainActor () -> [String]
    @ObservationIgnored private let ask: Question
    @ObservationIgnored private let isOnScreen: @MainActor () -> Bool
    @ObservationIgnored private var reading: Task<State, Never>?
    @ObservationIgnored private var lastRead: ContinuousClock.Instant?

    init(settings: AppSettings, printers: @escaping @MainActor () -> [String] = { NSPrinter.printerNames },
         ask: @escaping Question = PrinterSettingsReader.ask,
         isOnScreen: @escaping @MainActor () -> Bool = { NSApp?.occlusionState.contains(.visible) ?? true }) {
        self.settings = settings
        self.printers = printers
        self.ask = ask
        self.isOnScreen = isOnScreen
    }

    /// Reads the settings now; whoever asks while they are being read waits for the same answer.
    @discardableResult
    func read() async -> State {
        if let reading { return await reading.value }
        let task = Task { await find() }
        reading = task
        let found = await task.value
        reading = nil
        state = found
        lastRead = .now
        if case .read(let status, let printer) = found { heard?(status, printer) }
        return found
    }

    /// Whether Image Optimize is on, for the notice before a print to `printer`; nil when not known.
    /// A printer that has just been found silent is not waited for again.
    func imageOptimize(on printer: String) async -> Bool? {
        if isKnownSilent { return nil }
        guard case .read(let menu, let name) = await read(), name == printer else { return nil }
        return menu.imageOptimize
    }

    /// It has just been asked, for some seconds, without an answer.
    var isKnownSilent: Bool {
        if case .unavailable = state { return isRecent }
        return false
    }

    /// Keeps the settings up to date for as long as the caller shows them. Several windows may: the printer is asked for one of them.
    func follow(every interval: Duration = PrinterSettingsReader.interval) async {
        if !isRecent { state = .checking }
        while !Task.isCancelled {
            if isOnScreen() {
                if state == .checking || !wasRead(within: interval * 0.8) { await read() }
            } else {
                // Nobody can see them: the printer is left alone, and what was read grows old.
                state = .checking
            }
            try? await Task.sleep(for: interval)
        }
    }

    private var isRecent: Bool { wasRead(within: Self.interval * 2) }

    private func wasRead(within time: Duration) -> Bool { lastRead.map { $0.duration(to: .now) < time } ?? false }

    /// The SELPHY used last, else the first one set up on the Mac (as PrinterSetup proposes it).
    private func find() async -> State {
        let remembered = settings.printChoice.printer
        if !remembered.isEmpty, let answer = await ask(remembered) { return answer }
        for name in printers() where name != remembered {
            if let answer = await ask(name) { return answer }
        }
        return .unavailable(.noPrinter)
    }

    /// Everything here waits for others (the print system, Bonjour, the printer): off the main
    /// thread, and on a queue of its own rather than on the threads the app computes with.
    nonisolated private static let queue = DispatchQueue(label: "printer-settings", qos: .utility, attributes: .concurrent)

    nonisolated static func ask(_ printer: String) async -> State? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: answer(of: printer)) }
        }
    }

    nonisolated private static func answer(of printer: String) -> State? {
        guard let found = PrintQueue.status(of: printer), let queue = found,
              PrinterSetup.namesSELPHY(printer) || PrinterSetup.namesSELPHY(queue.makeAndModel) else { return nil }
        guard let address = PrinterAddress(deviceURI: queue.deviceURI) else { return .unavailable(.noAnswer) }
        if address == .usb { return .unavailable(.usb) }
        guard let host = address.resolvedHost(), let menu = CPNP.ask(host) else { return .unavailable(.noAnswer) }
        return .read(menu, printer: printer)
    }
}
