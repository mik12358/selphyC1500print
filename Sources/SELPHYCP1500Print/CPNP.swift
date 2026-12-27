import Foundation

/// Canon's own network protocol (CPNP), as far as the app uses it: one question, "what state are you
/// in?", which prints nothing and changes nothing. Not documented by Canon; the bytes read here were
/// found on the owner's CP1500 (Documentation/CPNP.md).
enum CPNP {
    static let port: UInt16 = 8609

    /// *Print Finish* in the printer's menu.
    enum Finish: UInt8, Sendable, CaseIterable { case glossy = 1, semiGloss = 3, satin = 4 }

    /// What the printer's menu is set to; nil for a value not known.
    struct MenuSettings: Equatable, Sendable {
        var imageOptimize: Bool?
        var finish: Finish?

        init(imageOptimize: Bool?, finish: Finish?) {
            self.imageOptimize = imageOptimize
            self.finish = finish
        }

        /// From the printer's status (512 bytes on the CP1500); nil when it is too short to hold them.
        init?(status: [UInt8]) {
            guard status.count >= 72 else { return nil }
            finish = Finish(rawValue: status[43])
            imageOptimize = switch status[44] {
            case 1: false
            case 2: true
            default: nil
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

    /// Asks the printer at `host` for its menu settings; nil when it does not answer. The printer lets some
    /// questions fall and answers the next one a second or two later (measured), so the question is
    /// repeated `attempts` times, each waiting `wait` seconds. Blocks: not for the main thread.
    static func menuSettings(of host: String, port: UInt16 = port, attempts: Int = 4, wait: TimeInterval = 1) -> MenuSettings? {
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
                if let status = status(in: Array(buffer[..<count]), id: id) { return MenuSettings(status: status) }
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
