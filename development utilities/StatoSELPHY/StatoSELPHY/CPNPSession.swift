import Foundation

/// A CPNP session: the printer hands itself to one program, over TCP. A sheet is printed only after
/// StartSpool and the picture; opening and closing a session prints nothing.
/// The order of the messages follows the notes of selphy-cli and selphy-print (both MIT).
/// All calls block: use from a background task. The session is always closed, also after an error.
enum CPNPSession {
    enum Finish: UInt8, CaseIterable, Sendable {
        case glossy = 2, semiGloss = 4, satin = 5
        var name: String {
            switch self {
            case .glossy: "Lucida"
            case .semiGloss: "Semilucida"
            case .satin: "Satinata"
            }
        }
    }

    struct Sheet: Sendable {
        var jpeg: Data
        var finish: Finish
        var imageOptimize: Bool
        static let width = 1248, height = 1872
    }

    struct Problem: LocalizedError { var errorDescription: String? }

    typealias Report = @Sendable (Line.Source, String) -> Void

    /// Opens a session, waits until the printer says it is ready for a job, and closes it.
    static func tryOut(_ host: String, report: @escaping Report) throws {
        try withConnection(to: host, report: report) { connection in
            try connection.waitUntilReady()
            report(.reply, "la stampante è pronta a ricevere una stampa: chiudo senza inviare nulla")
        }
    }

    /// Sends one borderless Postcard. Returns once the printer has the whole sheet.
    static func print(_ sheet: Sheet, on host: String, report: @escaping Report) throws {
        try withConnection(to: host, report: report) { connection in
            try connection.waitUntilReady()
            do {
                try connection.send(sheet)
            } catch {
                // Tell the printer to forget the job, whatever the reason.
                try? connection.write(command(2, size: 64))
                try? connection.write(command(3, size: 64))
                report(.sent, "annullamento della stampa")
                throw error
            }
        }
    }

    // MARK: - Messages (little-endian)

    static func command(_ code: UInt8, size: Int, total: Int? = nil) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: size)
        b[2] = code
        put(total ?? size, in: &b, at: 4)
        return b
    }

    static func startSpool(_ sheet: Sheet) -> [UInt8] {
        var b = command(7, size: 192)
        b[12] = 1                                // one sheet
        b[14] = 4                                // Postcard
        b[16] = 1                                // clear coat set per sheet
        b[17] = sheet.imageOptimize ? 3 : 2
        b[18] = 2                                // borderless
        b[19] = sheet.finish.rawValue
        put(sheet.jpeg.count, in: &b, at: 32)
        return b
    }

    static func transfer(_ sheet: Sheet, offset: Int, length: Int) -> [UInt8] {
        var b = command(1, size: 104, total: 104 + length)
        b[12] = 1
        put(sheet.jpeg.count, in: &b, at: 20)
        put(Sheet.width, in: &b, at: 24)
        put(Sheet.height, in: &b, at: 28)
        b[32] = 2                                // no pattern in the clear coat
        put(offset, in: &b, at: 96)
        put(length, in: &b, at: 100)
        return b + sheet.jpeg[(sheet.jpeg.startIndex + offset)..<(sheet.jpeg.startIndex + offset + length)]
    }

    private static func put(_ value: Int, in b: inout [UInt8], at position: Int) {
        for byte in 0..<4 { b[position + byte] = UInt8(value >> (8 * byte) & 0xFF) }
    }

    // MARK: - Opening and closing

    private static func withConnection(to host: String, report: @escaping Report, _ work: (Connection) throws -> Void) throws {
        guard let address = CPNP.resolve(host) else { throw Problem(errorDescription: "indirizzo non valido") }
        var hello = [UInt8](repeating: 0, count: 392)
        for (offset, name) in [(8, "Stato SELPHY"), (72, "SPL v2.0"), (136, "Square")] {
            for (index, unit) in name.utf16.enumerated() {
                hello[offset + index * 2] = UInt8(unit >> 8)
                hello[offset + index * 2 + 1] = UInt8(unit & 0xFF)
            }
        }
        report(.sent, "CPNP 0x10, apertura della sessione")
        // Sent once: a repeated opening could leave a second session behind.
        guard case .success(let answer?) = CPNP.ask(address, 0x10, payload: hello, wait: 4) else {
            throw Problem(errorDescription: "nessuna risposta all'apertura della sessione")
        }
        guard answer.result == 0 else { throw Problem(errorDescription: "sessione rifiutata: \(CPNP.refusal(answer.result))") }
        let session = answer.session
        guard session != 0 else { throw Problem(errorDescription: "la stampante non ha dato un numero di sessione") }
        defer {
            var closed = false
            for _ in 0..<3 where !closed {
                if case .success(let reply?) = CPNP.ask(address, 0x11, session: session, wait: 2) { closed = reply.result == 0 }
            }
            report(.sent, "CPNP 0x11, chiusura della sessione: "
                + (closed ? "confermata" : "NON confermata; se la stampante non risponde più, spegnila e riaccendila"))
        }
        let port = answer.payload.count >= 6 ? UInt16(answer.payload[4]) << 8 | UInt16(answer.payload[5]) : 0
        guard port != 0 else { throw Problem(errorDescription: "la stampante non ha indicato la porta dei dati") }
        report(.reply, "sessione \(session), porta dei dati \(port)")
        var target = address
        target.sin_port = port.bigEndian
        let connection = try Connection(target, session: session, report: report)
        defer { connection.close() }
        try connection.negotiateSize()
        try work(connection)
    }

    // MARK: - The TCP side

    private final class Connection {
        private let descriptor: Int32
        private let session: UInt16
        private let report: Report
        private var sequence: UInt16 = 0
        private var maximum = 4096

        struct Status: Equatable {
            var phase: Int, error: UInt32, request: Int, retry: Int, offset: Int, length: Int

            var text: String {
                let phases = [
                    0x00: "in attesa", 0x0F: "nessuna sessione", 0xF0: "chiusura", 0xFF: "avvio", 0xFF00: "annullamento",
                    0xFF01: "preparazione", 0xFF02: "scalda il giallo", 0xFF03: "stampa il giallo",
                    0xFF04: "scalda il magenta", 0xFF05: "stampa il magenta", 0xFF06: "scalda il ciano", 0xFF07: "stampa il ciano",
                    0xFF08: "scalda la protezione", 0xFF09: "stampa la protezione", 0xFF0A: "fine", 0xFF0C: "in pausa per un errore",
                    0xFF0D: "attende di riprendere", 0xFF10: "togliere il foglio", 0xFFFF: "errore grave",
                ]
                let requests = [0: "nessuna richiesta", 0x10000: "chiede l'inizio", 0x20000: "chiede l'immagine da \(offset), \(length) byte",
                                0x30000: "chiede la fine", 0x40000: "annulla", 0x70000: "ha tutto e avvia la stampa"]
                return [phases[phase] ?? "fase 0x" + String(phase, radix: 16),
                        requests[request] ?? "richiesta 0x" + String(request, radix: 16),
                        CPNP.errorName(error)].joined(separator: ", ")
            }
        }

        init(_ address: sockaddr_in, session: UInt16, report: @escaping Report) throws {
            self.session = session
            self.report = report
            descriptor = socket(AF_INET, SOCK_STREAM, 0)
            guard descriptor >= 0 else { throw Problem(errorDescription: "connessione non riuscita") }
            var yes: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            let flags = fcntl(descriptor, F_GETFL)
            _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
            var target = address
            let result = withUnsafePointer(to: &target) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            var problem: Int32 = result == 0 ? 0 : errno
            if problem == EINPROGRESS {
                var ready = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                if poll(&ready, 1, 5000) > 0 {
                    var size = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &problem, &size)
                } else {
                    problem = ETIMEDOUT
                }
            }
            guard problem == 0 else {
                Darwin.close(descriptor)
                throw Problem(errorDescription: "connessione dati non riuscita: \(String(cString: strerror(problem)))")
            }
            _ = fcntl(descriptor, F_SETFL, flags)
            var limit = timeval(tv_sec: 8, tv_usec: 0)
            setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        }

        func close() { Darwin.close(descriptor) }

        func negotiateSize() throws {
            _ = try exchange(0x52, [0, 0, 0x84, 0])
            let answer = try exchange(0x51)
            guard answer.count >= 4 else { throw Problem(errorDescription: "risposta incompleta sulla dimensione dei blocchi") }
            let size = answer[0..<4].reduce(0) { $0 << 8 | Int($1) }
            guard size > 0 else { throw Problem(errorDescription: "dimensione dei blocchi non valida") }
            maximum = min(size, 33792)
            report(.reply, "blocchi da \(size) byte al massimo")
        }

        /// The first readings may say "no session": the printer needs a moment.
        func waitUntilReady() throws {
            let end = Date.now.addingTimeInterval(15)
            var last: Status?
            while Date.now < end {
                try checkCancelled()
                let status = try readStatus(after: &last)
                if status.error != 0 { throw Problem(errorDescription: "la stampante segnala: \(CPNP.errorName(status.error))") }
                if status.request == 0x10000 { return }
                usleep(100_000)
            }
            throw Problem(errorDescription: "la stampante non si è dichiarata pronta in 15 secondi; non ho inviato nulla")
        }

        func send(_ sheet: Sheet) throws {
            report(.sent, "StartSpool: Postcard senza bordi, finitura \(sheet.finish.name.lowercased()), "
                + "Image Optimize \(sheet.imageOptimize ? "acceso" : "spento"), JPEG di \(sheet.jpeg.count) byte")
            try write(CPNPSession.startSpool(sheet))
            var last: Status?
            var served: Status?
            var complete = false
            var lastNews = Date.now
            while Date.now.timeIntervalSince(lastNews) < 60 {
                try checkCancelled()
                let before = last
                let status = try readStatus(after: &last)
                if status != before { lastNews = .now }
                if status.error != 0 { throw Problem(errorDescription: "la stampante segnala: \(CPNP.errorName(status.error))") }
                switch status.request {
                case 0x20000:
                    // The same request read twice is served once; a new `retry` asks for the data again.
                    var key = status
                    key.phase = 0
                    if key == served { break }
                    guard status.length > 0, status.offset >= 0, status.offset + status.length <= sheet.jpeg.count else {
                        throw Problem(errorDescription: "richiesta di dati non valida: \(status.text)")
                    }
                    try write(CPNPSession.transfer(sheet, offset: status.offset, length: status.length))
                    report(.sent, "immagine, byte \(status.offset)-\(status.offset + status.length - 1)")
                    served = key
                    if status.offset + status.length == sheet.jpeg.count { complete = true }
                case 0x30000:
                    try write(CPNPSession.command(3, size: 64))
                    guard complete else { throw Problem(errorDescription: "la stampante ha chiuso prima di avere tutta l'immagine") }
                    return
                case 0x70000 where complete, 0x10000 where complete:
                    // Like Canon's app with one sheet: the session is closed and the printer prints on its own.
                    report(.reply, "la stampante ha tutto il foglio: ora stampa da sola")
                    return
                case 0x40000:
                    throw Problem(errorDescription: "la stampante ha annullato la stampa")
                case 0x2FF00...0x2FFFF:
                    throw Problem(errorDescription: "la stampante chiede un disegno per lo strato protettivo, non previsto")
                default:
                    break
                }
                usleep(100_000)
            }
            throw Problem(errorDescription: "nessuna novità dalla stampante per un minuto")
        }

        private func checkCancelled() throws {
            if Task.isCancelled { throw Problem(errorDescription: "interrotto") }
        }

        private func readStatus(after last: inout Status?) throws -> Status {
            let b = try exchange(0x20)
            guard b.count >= 32 else { throw Problem(errorDescription: "stato della sessione incompleto") }
            func number(_ at: Int, _ size: Int) -> Int { (0..<size).reduce(0) { $0 | Int(b[at + $1]) << (8 * $1) } }
            let status = Status(phase: number(8, 2), error: UInt32(number(12, 4)), request: number(16, 4),
                                retry: number(20, 4), offset: number(24, 4), length: number(28, 4))
            if status != last { report(.reply, status.text) }
            last = status
            return status
        }

        /// Sends print commands; the printer may take only a part at a time.
        func write(_ data: [UInt8]) throws {
            var rest = data[...]
            let end = Date.now.addingTimeInterval(60)
            while !rest.isEmpty {
                guard Date.now < end else { throw Problem(errorDescription: "la stampante non accetta altri dati") }
                let part = Array(rest.prefix(maximum))
                let answer = try exchange(0x21, part)
                guard answer.count >= 4 else { throw Problem(errorDescription: "conferma dei dati incompleta") }
                let taken = answer[0..<4].reduce(0) { $0 << 8 | Int($1) }
                guard taken <= part.count else { throw Problem(errorDescription: "conferma dei dati non valida") }
                rest = rest.dropFirst(taken)
                if taken == 0 { usleep(200_000) }
            }
        }

        private func exchange(_ code: UInt8, _ payload: [UInt8] = []) throws -> [UInt8] {
            sequence = sequence == .max ? 1 : sequence + 1
            let id = [UInt8(sequence >> 8), UInt8(sequence & 0xFF)]
            let packet = CPNP.encode(code, id: id, session: session, payload: payload)
            var sent = 0
            while sent < packet.count {
                let count = packet[sent...].withUnsafeBytes { Darwin.send(descriptor, $0.baseAddress, $0.count, 0) }
                guard count > 0 else { throw Problem(errorDescription: "connessione persa durante l'invio") }
                sent += count
            }
            let header = try receive(16)
            let size = header[12..<16].reduce(0) { $0 << 8 | Int($1) }
            guard Array(header[0..<4]) == Array("CPNP".utf8), header[4] == 0x81, size <= 2 << 20 else {
                throw Problem(errorDescription: "risposta non riconosciuta")
            }
            let body = try receive(size)
            guard header[5] == code, Array(header[8..<10]) == id else { throw Problem(errorDescription: "risposta fuori sequenza") }
            let result = UInt16(header[6]) << 8 | UInt16(header[7])
            guard result == 0 else {
                throw Problem(errorDescription: "comando 0x\(String(code, radix: 16)) rifiutato: \(CPNP.refusal(result))")
            }
            return body
        }

        private func receive(_ count: Int) throws -> [UInt8] {
            var data = [UInt8](repeating: 0, count: count)
            var got = 0
            while got < count {
                let read = data[got...].withUnsafeMutableBytes { recv(descriptor, $0.baseAddress, $0.count, 0) }
                guard read > 0 else { throw Problem(errorDescription: "la stampante non risponde più nella sessione") }
                got += read
            }
            return data
        }
    }
}
