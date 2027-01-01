import AppKit
import Observation

/// The download counts of every release at one moment. GitHub only gives the current ones: the history is
/// made of the readings kept here.
struct Reading: Codable, Sendable {
    let date: Date
    /// Kept apart from the counts: in the first two readings some old versions are known only as a sum.
    let total: Int
    /// By release tag.
    let counts: [String: Int]
}

struct DownloadHistory: Codable, Sendable {
    /// When each release came out, by tag.
    var releases: [String: Date] = [:]
    /// Oldest first.
    var readings: [Reading] = []

    /// The last reading of each day, oldest first.
    var days: [Reading] {
        var result: [Reading] = []
        for reading in readings {
            if let last = result.last, Calendar.current.isDate(last.date, inSameDayAs: reading.date) { result.removeLast() }
            result.append(reading)
        }
        return result
    }

    /// One row for each version, newest first.
    func compare(_ before: Reading, _ after: Reading) -> [VersionRow] {
        releases.sorted { $0.value > $1.value }.compactMap { tag, released in
            guard before.counts[tag] != nil || after.counts[tag] != nil else { return nil }
            return VersionRow(tag: tag, released: released, before: count(tag, in: before), after: count(tag, in: after))
        }
    }

    /// A version that was not out yet had no downloads; one merely missing is unknown.
    func count(_ tag: String, in reading: Reading) -> Int? {
        reading.counts[tag] ?? ((releases[tag] ?? .distantPast) > reading.date ? 0 : nil)
    }

    /// One line for each version and reading, for a spreadsheet set to Italian.
    var csv: String {
        let format = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
            .dateTimeSeparator(.space).time(includingFractionalSeconds: false)
        var rows = ["Lettura;Versione;Uscita;Download"]
        for reading in readings {
            let date = reading.date.formatted(format)
            for (tag, released) in releases.sorted(by: { $0.value > $1.value }) {
                guard let count = reading.counts[tag] else { continue }
                rows.append("\(date);\(VersionRow.name(tag));\(released.formatted(format));\(count)")
            }
            rows.append("\(date);Totale;;\(reading.total)")
        }
        return rows.joined(separator: "\r\n") + "\r\n"
    }
}

struct VersionRow: Identifiable {
    let tag: String
    let released: Date
    let before: Int?
    let after: Int?
    var id: String { tag }
    var name: String { Self.name(tag) }
    var difference: Int? { if let before, let after { after - before } else { nil } }
    // Unknown counts sort below zero.
    var beforeKey: Int { before ?? -1 }
    var afterKey: Int { after ?? -1 }
    var differenceKey: Int { difference ?? .min }

    static func name(_ tag: String) -> String {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return version.replacing("_macos14-26", with: " per macOS 14-26")
    }
}

/// Reads the counters from GitHub and keeps every reading on this Mac.
@MainActor @Observable
final class Downloads {
    private(set) var history = DownloadHistory()
    private(set) var isReading = false
    private(set) var problem: String?
    /// False when the file on disk cannot be understood: it is then never written over.
    private var canSave = false
    private var file: URL { URL.applicationSupportDirectory.appending(path: "Stato SELPHY/download.json") }

    init() { load() }

    /// Reads when the app opens, then every six hours while it stays open; tries again after a failure.
    func keepReading() async {
        var pause: TimeInterval = 10 * 60
        while !Task.isCancelled {
            if -(history.readings.last?.date.timeIntervalSinceNow ?? -.infinity) > pause {
                await read()
            }
            pause = 6 * 60 * 60
            try? await Task.sleep(for: .seconds(10 * 60))
        }
    }

    func read() async {
        guard !isReading, canSave else { return }
        isReading = true
        defer { isReading = false }
        do {
            let releases = try await GitHub.releases()
            var updated = history
            var counts: [String: Int] = [:]
            for release in releases {
                updated.releases[release.tag] = release.published
                counts[release.tag] = release.downloads
            }
            updated.readings.append(Reading(date: .now, total: counts.values.reduce(0, +), counts: counts))
            updated.readings.sort { $0.date < $1.date }
            history = updated
            try save()
            problem = nil
        } catch {
            problem = "Lettura non riuscita: \(error.localizedDescription)"
        }
    }

    func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Download SELPHY CP1500 Print.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try writeCSV(to: url) } catch { problem = "Esportazione non riuscita: \(error.localizedDescription)" }
    }

    func writeCSV(to url: URL) throws {
        // The mark at the start tells Excel that the text is UTF-8.
        try Data(("\u{FEFF}" + history.csv).utf8).write(to: url, options: .atomic)
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            // The first time the history starts from the readings made by hand before this window existed.
            let isNew = !FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
            guard let source = isNew ? Bundle.main.url(forResource: "FirstReadings", withExtension: "json") : file else {
                throw CocoaError(.fileNoSuchFile)
            }
            history = try decoder.decode(DownloadHistory.self, from: Data(contentsOf: source))
            canSave = true
        } catch {
            problem = "Lo storico non si può leggere, quindi non lo modifico: \(file.path(percentEncoded: false)). \(error.localizedDescription)"
        }
    }

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(history).write(to: file, options: .atomic)
    }
}

/// The public list of the releases: no account is needed.
enum GitHub {
    struct Release: Decodable, Sendable {
        struct Asset: Decodable, Sendable {
            let name: String
            let download_count: Int
        }
        let tag_name: String
        let published_at: Date
        let assets: [Asset]

        var tag: String { tag_name }
        var published: Date { published_at }
        /// The app itself, not the .sha256 file beside it.
        var downloads: Int { assets.filter { $0.name.hasSuffix(".zip") }.reduce(0) { $0 + $1.download_count } }
    }

    struct Refused: LocalizedError {
        let status: Int
        var errorDescription: String? {
            [403, 429].contains(status) ? "GitHub ha ricevuto troppe richieste da questa rete, riprova fra un'ora."
                : "GitHub ha risposto con l'errore \(status)."
        }
    }

    static func releases() async throws -> [Release] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // Only for the CI, whose shared address GitHub often refuses.
        if let path = UserDefaults.standard.string(forKey: "releasesFile") {
            return try decoder.decode([Release].self, from: Data(contentsOf: URL(filePath: path)))
        }
        var all: [Release] = []
        for page in 1... {
            let url = URL(string: "https://api.github.com/repos/mik12358/selphyC1500print/releases?per_page=100&page=\(page)")!
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw Refused(status: status) }
            let releases = try decoder.decode([Release].self, from: data)
            all += releases
            if releases.count < 100 { break }
        }
        return all
    }
}
