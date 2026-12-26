import Foundation

/// The other two sources, read with the Mac's own command line tools.
enum SystemTools {
    /// The printer's status over IPP, the standard protocol behind AirPrint.
    static func ipp(_ host: String) -> String {
        let output = run("/usr/bin/ipptool", "-tv", "-T", "3", uri(host), "get-printer-attributes.test")
        return parseIPP(output)
    }

    private static func uri(_ host: String) -> String {
        // The port is changed only by the automatic test.
        let port = UserDefaults.standard.integer(forKey: "ippPort")
        return "ipp://\(host)\(port > 0 ? ":\(port)" : "")/ipp/print"
    }

    enum IPPRequest: String, Sendable {
        case attributes = "Get-Printer-Attributes", jobs = "Get-Jobs", validate = "Validate-Job", identify = "Identify-Printer"

        /// The request in ipptool's language. Validate-Job asks whether a borderless Postcard JPEG would
        /// be taken; it prints nothing.
        var test: String {
            let more = switch self {
            case .attributes: "ATTR keyword requested-attributes all"
            case .jobs: "ATTR keyword which-jobs completed\nATTR keyword requested-attributes all"
            case .identify: ""
            case .validate: """
                ATTR mimeMediaType document-format image/jpeg
                GROUP job-attributes-tag
                ATTR integer copies 1
                ATTR collection media-col {
                    MEMBER collection media-size { MEMBER integer x-dimension 10000 MEMBER integer y-dimension 14800 }
                    MEMBER integer media-top-margin 0 MEMBER integer media-bottom-margin 0
                    MEMBER integer media-left-margin 0 MEMBER integer media-right-margin 0
                }
                """
            }
            return """
                {
                NAME "\(rawValue)"
                OPERATION \(rawValue)
                GROUP operation-attributes-tag
                ATTR charset attributes-charset utf-8
                ATTR naturalLanguage attributes-natural-language en
                ATTR uri printer-uri $uri
                ATTR name requesting-user-name $user
                \(more)
                }
                """
        }
    }

    /// Sends one IPP request and returns the whole answer.
    static func send(_ request: IPPRequest, to host: String) -> String {
        let file = URL.temporaryDirectory.appending(path: "stato-selphy-\(UUID().uuidString).test")
        defer { try? FileManager.default.removeItem(at: file) }
        do { try Data(request.test.utf8).write(to: file) } catch { return error.localizedDescription }
        let output = run("/usr/bin/ipptool", "-tv", "-T", "5", uri(host), file.path(percentEncoded: false))
        guard let answer = output.range(of: "RECEIVED:") else {
            return output.isEmpty ? "NESSUNA RISPOSTA" : output.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return output[answer.lowerBound...].split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The usage counters that Canon's own app reads (the address comes from offprint's notes).
    static func counters(_ host: String) -> String {
        let output = run("/usr/bin/curl", "-s", "-S", "-m", "5", "-w", "\nHTTP %{http_code}", "--stderr", "-",
                         "http://\(host):52280/scapi/prt_hist/")
        return output.isEmpty ? "NESSUNA RISPOSTA" : String(output.prefix(8000))
    }

    static func parseIPP(_ output: String) -> String {
        let found = output.split(separator: "\n").compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for name in ["printer-state", "printer-state-reasons", "media-ready"] where trimmed.hasPrefix(name + " (") {
                guard let equals = trimmed.range(of: " = ") else { return nil }
                return name + " " + trimmed[equals.upperBound...]
            }
            return nil
        }
        return found.isEmpty ? "NESSUNA RISPOSTA" : found.joined(separator: ", ")
    }

    /// What the Mac's print queues say: the SELPHY's, and any other that is not idle.
    static func queues() -> String { parseQueues(run("/usr/bin/lpstat", "-l", "-p")) }

    static func parseQueues(_ output: String) -> String {
        var queues: [[String]] = []
        for line in output.split(separator: "\n").map(String.init) {
            if line.hasPrefix("printer ") {
                queues.append([line])
            } else if !queues.isEmpty {
                let text = line.trimmingCharacters(in: .whitespaces)
                // Kept: the reasons ("Alerts: …") and the free message of the print system.
                let isDetail = text.range(of: #"^[A-Z][A-Za-z ]+:"#, options: .regularExpression) != nil
                if text.hasPrefix("Alerts:") || (!isDetail && text != "Banner required" && !text.isEmpty && !text.hasPrefix("(")) {
                    queues[queues.count - 1].append(text)
                }
            }
        }
        let shown = queues.filter { queue in
            let name = queue[0].lowercased()
            return name.contains("selphy") || name.contains("canon") || !name.contains(" is idle")
        }
        return shown.isEmpty ? "nessuna coda SELPHY" : shown.map { $0.joined(separator: " | ") }.joined(separator: " || ")
    }

    private static func run(_ path: String, _ arguments: String...) -> String {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        // The answers are read by the program: always in English.
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C", "LANG": "C"]) { $1 }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let identifier = process.processIdentifier
        let timeout = DispatchWorkItem { kill(identifier, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 6, execute: timeout)
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        timeout.cancel()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
