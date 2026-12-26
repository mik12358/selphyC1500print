import Foundation

/// The requests of Canon's CPNP protocol that need no session (UDP port 8609). They only read:
/// nothing is printed and nothing is changed. Sessions are in CPNPSession.swift.
enum CPNP {
    struct Reply: Sendable { var result: UInt16; var session: UInt16; var payload: [UInt8]; var sender: String }

    struct Answer: Sendable { var text: String; var bytes: [UInt8] = [] }

    private static let identityCommand: UInt8 = 0x30, statusCommand: UInt8 = 0x20

    static func status(of host: String) -> Answer {
        guard let address = resolve(host) else { return Answer(text: "indirizzo non valido") }
        switch ask(address, statusCommand, wait: 1) {
        case .failure(let problem):
            return Answer(text: "invio non riuscito (\(problem.localizedDescription)): controlla Impostazioni di Sistema > Privacy e sicurezza > Rete locale")
        case .success(nil):
            return Answer(text: "NESSUNA RISPOSTA")
        case .success(let reply?):
            return Answer(text: describe(reply.payload), bytes: reply.payload)
        }
    }

    static func discover() -> String? {
        guard let everyone = resolve("255.255.255.255"),
              case .success(let reply?) = ask(everyone, identityCommand, payload: [0, 0, 0, 0], wait: 3) else { return nil }
        return reply.sender
    }

    /// Who the printer says it is (IEEE 1284 identity).
    static func identity(of host: String) -> String {
        query(host, identityCommand, payload: [0, 0, 0, 0]) { String(decoding: $0.dropFirst(2).filter { $0 != 0 }, as: UTF8.self) }
    }

    static func network(of host: String) -> String {
        query(host, 0x01) { b in
            guard b.count >= 16 else { return hex(b) }
            return "MAC \(b[6..<12].map { String(format: "%02x", $0) }.joined(separator: ":")), "
                + "IP \(b[12..<16].map { String($0) }.joined(separator: "."))"
        }
    }

    /// The whole status, with every byte.
    static func fullStatus(of host: String) -> String {
        query(host, statusCommand) { b in
            guard b.count >= 146 else { return hex(b) }
            func word(_ at: Int) -> Int { Int(b[at]) | Int(b[at + 1]) << 8 }
            let firmware = b[80..<84].map { String(UnicodeScalar($0)) }.joined(separator: ".")
            return """
                \(describe(b))
                firmware \(firmware), JPEG da \(word(132))x\(word(134)) a \(word(136))x\(word(138)) punti
                \(hex(b))
                """
        }
    }

    private static func query(_ host: String, _ command: UInt8, payload: [UInt8] = [], read: ([UInt8]) -> String) -> String {
        guard let address = resolve(host) else { return "indirizzo non valido" }
        for _ in 0..<3 {
            switch ask(address, command, payload: payload, wait: 1) {
            case .failure(let problem): return "invio non riuscito: \(problem.localizedDescription)"
            case .success(nil): continue
            case .success(let reply?):
                return reply.result == 0 ? read(reply.payload) : "rifiutato: \(refusal(reply.result))"
            }
        }
        return "NESSUNA RISPOSTA dopo 3 tentativi"
    }

    static func refusal(_ code: UInt16) -> String {
        switch code {
        case 0x8501: "c'è già una sessione aperta (0x8501)"
        case 0x8502: "stampante occupata (0x8502)"
        default: "codice 0x" + String(code, radix: 16)
        }
    }

    /// Rows of 32 bytes with their position; rows of zeros are left out.
    static func hex(_ b: [UInt8]) -> String {
        stride(from: 0, to: b.count, by: 32).compactMap { start in
            let row = b[start..<min(start + 32, b.count)]
            guard row.contains(where: { $0 != 0 }) else { return nil }
            return String(format: "%3d: ", start) + row.map { String(format: "%02x", $0) }.joined(separator: " ")
        }.joined(separator: "\n")
    }

    /// Names from the notes of selphy-cli (MIT, github.com/songquanpeng/selphy-cli).
    static func errorName(_ code: UInt32) -> String {
        let names: [UInt32: String] = [
            0: "nessun errore", 0x10A: "togliere il foglio stampato", 0x10101: "carta finita",
            0x10102: "cassetto della carta assente", 0x10103: "cassetto della carta di formato sbagliato",
            0x10109: "sportello della carta aperto", 0x1010C: "carta di formato sbagliato", 0x1010D: "carta inserita male",
            0x10201: "cartuccia finita", 0x10202: "cartuccia assente", 0x10203: "cartuccia di formato sbagliato",
            0x10204: "cartuccia di tipo sbagliato", 0x10205: "cartuccia sconosciuta",
            0x10302: "mancano carta e cartuccia", 0x10303: "carta e cartuccia di formato diverso",
            0x1FF03: "batteria scarica", 0x3FF05: "JPEG non leggibile", 0xFF0104: "carta inceppata",
            0xFF0202: "errore della cartuccia", 0xFF0206: "problema con la cartuccia",
            0xFFFF00: "errore della stampante", 0xFFFF04: "comando non valido",
        ]
        return names[code] ?? "errore 0x" + String(code, radix: 16)
    }

    static func describe(_ b: [UInt8]) -> String {
        guard b.count >= 72 else { return "risposta breve: " + b.map { String(format: "%02x", $0) }.joined() }
        let states: [UInt8: String] = [1: "libera", 2: "occupata", 241: "in errore"]
        let papers: [UInt8: String] = [1: "assente", 2: "Card", 3: "L", 4: "Postcard"]
        let powers: [UInt8: String] = [0: "rete", 1: "batteria", 2: "USB"]
        let error = (0..<4).reduce(UInt32(0)) { $0 | UInt32(b[68 + $1]) << (8 * UInt32($1)) }
        let battery = b[67] == 255 ? "" : " \(b[67])/4"
        return [
            states[b[0]] ?? "stato \(b[0])",
            errorName(error),
            "carta " + (papers[b[2]] ?? "\(b[2])"),
            "cartuccia " + (papers[b[3]] ?? "\(b[3])"),
            "alimentazione " + (powers[b[66]] ?? "\(b[66])") + battery,
        ].joined(separator: ", ")
    }

    // MARK: - Network

    static func resolve(_ host: String) -> sockaddr_in? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "8609", &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        return first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
    }

    /// The 16-byte header (big-endian) and the payload.
    static func encode(_ command: UInt8, id: [UInt8], session: UInt16, payload: [UInt8]) -> [UInt8] {
        let count = UInt32(payload.count)
        return Array("CPNP".utf8) + [1, command, 0, 0] + id + [UInt8(session >> 8), UInt8(session & 0xFF)]
            + [UInt8(count >> 24), UInt8(count >> 16 & 0xFF), UInt8(count >> 8 & 0xFF), UInt8(count & 0xFF)] + payload
    }

    /// Sends one request and waits for its own answer; nil when nobody answers in time.
    static func ask(_ address: sockaddr_in, _ command: UInt8, session: UInt16 = 0, payload: [UInt8] = [],
                    wait: TimeInterval) -> Result<Reply?, POSIXError> {
        func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return .failure(failure()) }
        defer { close(descriptor) }
        var yes: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

        let id = [UInt8.random(in: 0...255), UInt8.random(in: 1...255)]
        let packet = encode(command, id: id, session: session, payload: payload)
        var target = address
        let sent = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(descriptor, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent == packet.count else { return .failure(failure()) }

        let end = Date.now.addingTimeInterval(wait)
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let left = end.timeIntervalSinceNow
            guard left > 0 else { return .success(nil) }
            var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&ready, 1, Int32(left * 1000) + 1) > 0 else { continue }
            var sender = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(descriptor, &buffer, buffer.count, 0, $0, &length)
                }
            }
            guard count >= 0 else { return .success(nil) }
            guard count >= 16, Array(buffer[0..<4]) == Array("CPNP".utf8), buffer[4] == 0x81,
                  buffer[5] == command, Array(buffer[8..<10]) == id else { continue }
            return .success(Reply(result: UInt16(buffer[6]) << 8 | UInt16(buffer[7]),
                                  session: UInt16(buffer[10]) << 8 | UInt16(buffer[11]),
                                  payload: Array(buffer[16..<count]), sender: String(cString: inet_ntoa(sender.sin_addr))))
        }
    }
}
