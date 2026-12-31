import Foundation

/// Canon's own network protocol (CPNP), as far as the app uses it: one question, "what state are you
/// in?", which prints nothing and changes nothing. Not documented by Canon; the bytes read here were
/// found on the owner's CP1500 (Documentation/CPNP.md).
enum CPNP {
    static let port: UInt16 = 8609

    /// *Print Finish* in the printer's menu.
    enum Finish: UInt8, Sendable, CaseIterable { case glossy = 1, semiGloss = 3, satin = 4 }

    /// The paper cassette, or the ink cassette, in the printer. `large` is Canon's L size.
    enum Cassette: UInt8, Sendable { case missing = 1, card, large, postcard }

    /// What the printer says of itself; nil for a value not known.
    struct Status: Equatable, Sendable {
        /// What its menu is set to.
        var imageOptimize: Bool?
        var finish: Finish?
        var paper: Cassette?
        var ink: Cassette?
        /// What stops it now.
        var problem: Problem?

        init(imageOptimize: Bool? = nil, finish: Finish? = nil, paper: Cassette? = nil, ink: Cassette? = nil, problem: Problem? = nil) {
            self.imageOptimize = imageOptimize
            self.finish = finish
            self.paper = paper
            self.ink = ink
            self.problem = problem
        }

        /// From the printer's status (512 bytes on the CP1500); nil when it is too short to hold them.
        init?(bytes: [UInt8]) {
            guard bytes.count >= 72 else { return nil }
            paper = Cassette(rawValue: bytes[2])
            ink = Cassette(rawValue: bytes[3])
            finish = Finish(rawValue: bytes[43])
            imageOptimize = switch bytes[44] {
            case 1: false
            case 2: true
            default: nil
            }
            let code = bytes[68...71].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            problem = Problem(code: code, isInError: bytes[0] == 241)
        }

        /// What would stop a print that has not been sent yet. The printer reports an error only once a job needs what is
        /// missing: before it, the cassettes themselves tell. `onPostcard`: the print is for the Postcard.
        func problemBeforePrinting(onPostcard: Bool) -> Problem? {
            // Left from an earlier picture: it says nothing of this one.
            if let problem, problem != .pictureUnreadable { return problem }
            switch (paper, ink) {
            case (.missing?, .missing?): return .cassettesMissing
            case (.missing?, _): return .paperCassetteMissing
            case (_, .missing?): return .inkMissing
            default: break
            }
            guard onPostcard else { return nil }
            if let paper, paper != .postcard { return .wrongPaperCassette }
            if let ink, ink != .postcard { return .wrongInk }
            return nil
        }
    }

    /// The errors of the printer. Only the missing paper cassette was seen on the owner's CP1500; the other codes
    /// are those reported by other projects (Documentation/CPNP.md).
    enum Problem: Equatable, Sendable, CaseIterable {
        case outOfPaper, paperCassetteMissing, wrongPaperCassette, paperCoverOpen, wrongPaper, paperBadlyLoaded, paperJam
        case inkUsedUp, inkMissing, wrongInk, inkNotRecognised
        case cassettesMissing, cassettesDiffer
        case finishedPrintsInTheWay, batteryFlat, pictureUnreadable
        /// In error, with a code not known here.
        case other

        /// nil: no error. A code not known counts only while the printer says it is in error.
        init?(code: UInt32, isInError: Bool) {
            switch code {
            case 0x10101: self = .outOfPaper
            case 0x10102: self = .paperCassetteMissing
            case 0x10103: self = .wrongPaperCassette
            case 0x10109: self = .paperCoverOpen
            case 0x1010C: self = .wrongPaper
            case 0x1010D: self = .paperBadlyLoaded
            case 0x10201: self = .inkUsedUp
            case 0x10202: self = .inkMissing
            case 0x10203: self = .wrongInk
            case 0x10204, 0x10205, 0xFF0202, 0xFF0206: self = .inkNotRecognised
            case 0x10302: self = .cassettesMissing
            case 0x10303: self = .cassettesDiffer
            case 0x10A: self = .finishedPrintsInTheWay
            case 0x1FF03: self = .batteryFlat
            case 0x3FF05: self = .pictureUnreadable
            case 0xFF0104: self = .paperJam
            default:
                guard isInError else { return nil }
                self = .other
            }
        }

        /// What the user must do.
        var explanation: String {
            switch self {
            case .outOfPaper: tr("No paper: put paper in the cassette.")
            case .paperCassetteMissing: tr("The paper cassette is missing: put it back.")
            case .wrongPaperCassette: tr("The paper cassette in the printer is for another paper size.")
            case .paperCoverOpen: tr("The paper cover is open: close it.")
            case .wrongPaper: tr("The paper in the cassette is of another size.")
            case .paperBadlyLoaded: tr("The paper is not loaded properly: take the cassette out and put the paper in again.")
            case .paperJam: tr("Paper jam: follow the instructions on the printer's screen.")
            case .inkUsedUp: tr("The ink cassette is used up: put in a new one.")
            case .inkMissing: tr("The ink cassette is missing: put it in.")
            case .wrongInk: tr("The ink cassette in the printer is for another paper size.")
            case .inkNotRecognised: tr("The printer does not recognise the ink cassette: take it out and check it.")
            case .cassettesMissing: tr("The paper cassette and the ink cassette are missing: put them in.")
            case .cassettesDiffer: tr("The paper cassette and the ink cassette are for different sizes.")
            case .finishedPrintsInTheWay: tr("Take the finished prints out of the printer.")
            case .batteryFlat: tr("The printer's battery is flat: connect the power supply.")
            case .pictureUnreadable: tr("The printer could not read the picture.")
            case .other: tr("The printer reports a problem: look at its screen.")
            }
        }
    }

    private static let statusCommand: UInt8 = 0x20
    private static let headerSize = 16

    /// The question: a header of 16 bytes, with an `id` that the answer repeats.
    static func statusRequest(id: (UInt8, UInt8)) -> [UInt8] {
        Array("CPNP".utf8) + [1, statusCommand, 0, 0, id.0, id.1, 0, 0, 0, 0, 0, 0]
    }

    /// The status in an answer; nil when it is not the answer to the question `id`, or is a refusal.
    static func status(in answer: [UInt8], id: (UInt8, UInt8)) -> [UInt8]? {
        guard answer.count >= headerSize, answer.starts(with: Array("CPNP".utf8)), answer[4] == 0x81, answer[5] == statusCommand,
              answer[6] == 0, answer[7] == 0, answer[8] == id.0, answer[9] == id.1 else { return nil }
        return Array(answer[headerSize...])
    }

    /// Asks the printer at `host` how it is; nil when it does not answer. The printer lets some
    /// questions fall and answers the next one a second or two later (measured), so the question is
    /// repeated `attempts` times, each waiting `wait` seconds. Blocks: not for the main thread.
    static func ask(_ host: String, port: UInt16 = port, attempts: Int = 4, wait: TimeInterval = 1) -> Status? {
        guard let address = resolve(host, port: port) else { return nil }
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        // Connected to the printer: the sandbox lets the app receive only from where it has sent to.
        let connected = withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }
        let id = (UInt8.random(in: 0...255), UInt8.random(in: 1...255))
        let request = statusRequest(id: id)
        var buffer = [UInt8](repeating: 0, count: 2048)
        for _ in 0..<attempts {
            // A question that cannot be sent (no network, permission refused or still being asked) is
            // one without an answer: the next attempt comes after the same wait.
            _ = send(descriptor, request, request.count, 0)
            let end = ContinuousClock.now + .seconds(wait)
            while true {
                let left = (end - ContinuousClock.now) / Duration.milliseconds(1)
                guard left > 0 else { break }
                var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                guard poll(&ready, 1, Int32(left.rounded(.up))) > 0 else { continue }
                let count = recv(descriptor, &buffer, buffer.count, 0)
                guard count > 0 else {
                    // Refused: what is left of this attempt is waited for, not spent asking over and over.
                    Thread.sleep(forTimeInterval: max(0, left / 1000))
                    break
                }
                // The id stays the same: a late answer to an earlier attempt is as good.
                if let status = status(in: Array(buffer[..<count]), id: id) { return Status(bytes: status) }
            }
        }
        return nil
    }

    private static func resolve(_ host: String, port: UInt16) -> sockaddr_in? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        return first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
    }
}
