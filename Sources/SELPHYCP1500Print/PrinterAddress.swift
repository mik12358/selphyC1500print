import CPrintQueue
import Foundation

/// How the Mac reaches a printer, from the address of its queue (CUPS device-uri).
enum PrinterAddress: Equatable, Sendable {
    /// Connected by cable: no network to ask over.
    case usb
    /// By its Bonjour name, as macOS adds an AirPrint printer.
    case service(name: String, type: String, domain: String)
    case host(String)

    init?(deviceURI: String) {
        guard let mark = deviceURI.range(of: "://") else { return nil }
        if deviceURI[..<mark.lowerBound].lowercased().contains("usb") { self = .usb; return }
        let authority = deviceURI[mark.upperBound...].prefix { $0 != "/" && $0 != "?" }
        guard let place = String(authority).removingPercentEncoding, !place.isEmpty else { return nil }
        // "Canon SELPHY CP1500._ipp._tcp.local.": the name itself may hold dots.
        if let transport = place.range(of: "._tcp", options: .backwards),
           let service = place.range(of: "._", options: .backwards, range: place.startIndex..<transport.lowerBound) {
            let domain = place[transport.upperBound...].prefix { $0 != ":" }.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            self = .service(name: String(place[..<service.lowerBound]),
                            type: String(place[place.index(after: service.lowerBound)..<transport.upperBound]),
                            domain: domain.isEmpty ? "local" : domain)
            return
        }
        let host = place.split(separator: "@").last.map(String.init) ?? place
        if host.hasPrefix("[") {
            self = .host(String(host.dropFirst().prefix { $0 != "]" }))
        } else {
            self = .host(String(host.prefix { $0 != ":" }))
        }
    }

    /// The name or number to send to; nil over USB or when the printer is not on the network. Blocks.
    func resolvedHost(timeout: Duration = .seconds(2)) -> String? { resolved(timeout: timeout)?.host }

    /// The same, with the port its Bonjour service names (nil for a host: it is in the queue's address).
    func resolved(timeout: Duration = .seconds(2)) -> (host: String, port: Int?)? {
        switch self {
        case .usb: return nil
        case .host(let host): return (host, nil)
        case .service(let name, let type, let domain):
            var host = [CChar](repeating: 0, count: 1024)
            var port: Int32 = 0
            let milliseconds = Int32(timeout / .milliseconds(1))
            guard selphy_resolve_service(name, type, domain, milliseconds, &host, host.count, &port) == 1 else { return nil }
            return (String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self), port > 0 ? Int(port) : nil)
        }
    }
}
