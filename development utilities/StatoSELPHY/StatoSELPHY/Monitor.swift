import AppKit
import Observation

struct Line: Identifiable, Sendable {
    enum Source: String, Sendable { case cpnp = "CPNP", ipp = "IPP", mac = "MAC", bytes = "byte", sent = "INVIO", reply = "RISP." }
    let id: Int
    let time: String
    let source: Source
    let text: String
    var plain: String {
        "\(time)  \(source.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0))  \(text.replacing("\n", with: "\n                 "))"
    }
}

/// Asks the three sources over and over and keeps a line each time one of them changes its answer.
@MainActor @Observable
final class Monitor {
    private(set) var lines: [Line] = []
    private(set) var isRunning = false
    private(set) var isSearching = false
    /// A message sent by the user is under way; a session leaves the printer to it alone.
    private(set) var isSending = false
    private(set) var isInSession = false
    private(set) var message = "Scrivi l'indirizzo IP della stampante, premi Avvia e stampa una foto."

    private var tasks: [Task<Void, Never>] = []
    private var sending: Task<Void, Never>?
    private var last: [Line.Source: String] = [:]
    private var lastBytes: [UInt8] = []
    private var file: URL?
    private var handle: FileHandle?

    func search() async -> String? {
        isSearching = true
        defer { isSearching = false }
        message = "Cerco la stampante…"
        let found = await Task.detached { CPNP.discover() }.value
        message = found.map { "Trovata: \($0)." }
            ?? "Nessuna stampante trovata: scrivi l'indirizzo che la SELPHY mostra nelle impostazioni Wi-Fi."
        return found
    }

    func start(_ host: String) {
        lines = []; last = [:]; lastBytes = []
        openLog(host)
        isRunning = true
        // One loop per source: a slow answer from one does not hold back the others.
        tasks = [
            Task { [weak self] in
                while !Task.isCancelled {
                    if self?.isInSession == true { try? await Task.sleep(for: .seconds(1)); continue }
                    let answer = await Task.detached { CPNP.status(of: host) }.value
                    if Task.isCancelled { return }
                    self?.receive(answer)
                    try? await Task.sleep(for: .seconds(1))
                }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    if self?.isInSession == true { try? await Task.sleep(for: .seconds(1)); continue }
                    let answer = await Task.detached { SystemTools.ipp(host) }.value
                    if Task.isCancelled { return }
                    self?.add(.ipp, answer)
                    try? await Task.sleep(for: .seconds(1))
                }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    let answer = await Task.detached { SystemTools.queues() }.value
                    if Task.isCancelled { return }
                    self?.add(.mac, answer)
                    try? await Task.sleep(for: .seconds(1))
                }
            },
        ]
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        isRunning = false
        try? handle?.close()
        handle = nil
        if let file { message = "Fermato. Registro salvato: \(file.lastPathComponent)" }
    }

    // MARK: - Messages sent by the user

    enum Request: String, CaseIterable, Identifiable {
        case identity = "Identità (CPNP)"
        case network = "Dati di rete (CPNP)"
        case status = "Stato completo, byte per byte (CPNP)"
        case attributes = "Tutti gli attributi (IPP)"
        case jobs = "Stampe concluse (IPP)"
        case validate = "Accetterebbe una Postcard senza bordi? (IPP)"
        case identify = "Fatti riconoscere (IPP)"
        case counters = "Contatori di stampa (HTTP)"
        var id: String { rawValue }
    }

    func send(_ request: Request, to host: String) {
        perform(host, session: false) { report in
            report(.sent, request.rawValue)
            let answer = switch request {
            case .identity: CPNP.identity(of: host)
            case .network: CPNP.network(of: host)
            case .status: CPNP.fullStatus(of: host)
            case .attributes: SystemTools.send(.attributes, to: host)
            case .jobs: SystemTools.send(.jobs, to: host)
            case .validate: SystemTools.send(.validate, to: host)
            case .identify: SystemTools.send(.identify, to: host)
            case .counters: SystemTools.counters(host)
            }
            report(.reply, answer)
        }
    }

    func trySession(_ host: String) {
        perform(host, session: true) { try CPNPSession.tryOut(host, report: $0) }
    }

    func print(_ photo: URL, finish: CPNPSession.Finish, imageOptimize: Bool, on host: String) {
        perform(host, session: true) { report in
            let sheet = CPNPSession.Sheet(jpeg: try TestPicture.jpeg(from: photo), finish: finish, imageOptimize: imageOptimize)
            try CPNPSession.print(sheet, on: host, report: report)
        }
    }

    /// Stops the session under way; it is closed properly before anything else can be sent.
    func interrupt() { sending?.cancel() }

    private func perform(_ host: String, session: Bool, _ work: @escaping @Sendable (@escaping CPNPSession.Report) throws -> Void) {
        guard !isSending else { return }
        if !isRunning { start(host) }
        isSending = true
        isInSession = session
        sending = Task {
            let (reports, continuation) = AsyncStream.makeStream(of: (Line.Source, String).self)
            let job = Task.detached {
                do { try work { continuation.yield(($0, $1)) } } catch {
                    continuation.yield((.reply, "NON RIUSCITO: \(error.localizedDescription)"))
                }
                continuation.finish()
            }
            await withTaskCancellationHandler {
                // Read outside this task, so that the last lines are kept after an interruption.
                await Task { for await (source, text) in reports { append(source, text) } }.value
            } onCancel: { job.cancel() }
            isSending = false
            isInSession = false
        }
    }

    func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.map(\.plain).joined(separator: "\n"), forType: .string)
    }

    func showLog() {
        if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    }

    private func receive(_ answer: CPNP.Answer) {
        add(.cpnp, answer.text)
        guard !answer.bytes.isEmpty else { return }
        // Bytes that change without a known meaning are kept too: something useful may be there.
        if lastBytes.count == answer.bytes.count {
            let changes = zip(lastBytes, answer.bytes).enumerated()
                .filter { $0.element.0 != $0.element.1 }
                .map { String(format: "%d:%02x>%02x", $0.offset, $0.element.0, $0.element.1) }
            if !changes.isEmpty { append(.bytes, changes.joined(separator: " ")) }
        }
        lastBytes = answer.bytes
    }

    private func add(_ source: Line.Source, _ text: String) {
        guard isRunning, last[source] != text else { return }
        last[source] = text
        append(source, text)
    }

    private func append(_ source: Line.Source, _ text: String) {
        let line = Line(id: lines.count, time: Date.now.formatted(.verbatim(
            "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
            timeZone: .current, calendar: .current)), source: source, text: text)
        lines.append(line)
        try? handle?.write(contentsOf: Data((line.plain + "\n").utf8))
    }

    /// ~/Library/Logs/Stato SELPHY: writable without asking for access to the Desktop.
    private func openLog(_ host: String) {
        try? handle?.close()
        handle = nil; file = nil
        let folder = URL.libraryDirectory.appending(path: "Logs/Stato SELPHY", directoryHint: .isDirectory)
        let stamp = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        let url = folder.appending(path: "Stato SELPHY \(stamp).log")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("Stampante \(host), \(stamp)\n".utf8).write(to: url)
            let opened = try FileHandle(forWritingTo: url)
            try opened.seekToEnd()
            handle = opened; file = url
            message = "In ascolto di \(host): ora stampa una foto. Premi Ferma quando è uscita."
        } catch {
            message = "In ascolto, ma il registro non si può salvare su disco: \(error.localizedDescription)"
        }
    }
}
