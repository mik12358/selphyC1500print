import AppKit
import CryptoKit
import Foundation
import Observation

/// A version number such as 1.0.2. A leading "v" and anything after "-" or "+" are ignored;
/// missing parts count as 0, so 1.0 and 1.0.0 are the same version.
struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    let parts: [Int]

    init?(_ text: String) {
        var core = Substring(text.trimmingCharacters(in: .whitespaces))
        if core.first == "v" || core.first == "V" { core = core.dropFirst() }
        core = core.prefix { $0 != "-" && $0 != "+" && $0 != " " }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.count <= 4 else { return nil }
        var values: [Int] = []
        for part in parts {
            guard let part, part >= 0 else { return nil }
            values.append(part)
        }
        self.parts = values
    }

    var description: String { parts.map(String.init).joined(separator: ".") }

    private static func padded(_ a: AppVersion, _ b: AppVersion) -> ([Int], [Int]) {
        let count = max(a.parts.count, b.parts.count)
        return (a.parts + Array(repeating: 0, count: count - a.parts.count),
                b.parts + Array(repeating: 0, count: count - b.parts.count))
    }

    static func == (a: AppVersion, b: AppVersion) -> Bool {
        let (x, y) = padded(a, b)
        return x == y
    }

    static func < (a: AppVersion, b: AppVersion) -> Bool {
        let (x, y) = padded(a, b)
        return x.lexicographicallyPrecedes(y)
    }
}

/// A release as GitHub's REST API describes it (only the fields the app uses).
struct Release: Decodable, Sendable, Identifiable, Equatable {
    struct Asset: Decodable, Sendable, Equatable {
        let name: String
        let browserDownloadURL: URL
        let size: Int

        enum CodingKeys: String, CodingKey {
            case name, size
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool
    let publishedAt: Date?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case name, body, draft, prerelease, assets
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case publishedAt = "published_at"
    }

    var id: String { tagName }

    /// The edition the release is for: what follows "_" in the tag (v2.0.4_macos14-26); nil for the
    /// normal app. Up to 2.0.4 the app cannot read a version in such a tag, so it never offers one.
    var edition: String? { tagName.firstIndex(of: "_").map { String(tagName[tagName.index(after: $0)...]) } }
    var version: AppVersion? { AppVersion(String(tagName.prefix { $0 != "_" })) }

    /// The zipped app the release workflow publishes: SELPHY-CP1500-Print-<version>-macOS.zip, or
    /// SELPHY-CP1500-Print-<version>-<edition>.zip.
    var appZip: Asset? {
        if let edition { return assets.first { $0.name.hasSuffix("-\(edition).zip") } }
        return assets.first { $0.name.hasSuffix("-macOS.zip") } ?? assets.first { $0.name.lowercased().hasSuffix(".zip") }
    }

    /// The SHA-256 file published next to the zip, if any.
    var checksum: Asset? {
        guard let zip = appZip else { return nil }
        return assets.first { $0.name == zip.name + ".sha256" }
    }
}

/// The releases newer than the running app, newest first (never empty).
struct UpdateOffer: Sendable, Equatable {
    let current: AppVersion
    let releases: [Release]

    var latest: Release { releases[0] }
    var latestVersion: AppVersion { latest.version ?? current }
}

/// The pure parts of the update check: which releases count, when to ask, the checksum.
enum UpdateCheck {
    /// The project's published releases (the release workflow publishes only from `main`).
    static let releasesURL = URL(string: "https://api.github.com/repos/mik12358/selphyC1500print/releases?per_page=30")!
    /// The automatic check asks at most once in this interval.
    static let interval: TimeInterval = 24 * 60 * 60

    static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        // A clock moved backwards counts as due, so that a wrong date cannot stop the checks.
        return now.timeIntervalSince(lastCheck) >= interval || now < lastCheck
    }

    static func releases(from data: Data) throws -> [Release] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([Release].self, from: data)
    }

    /// The releases of this edition newer than `current` that carry its app, newest first; nil when
    /// there is none. Drafts never count; pre-releases only for the edition for an older macOS, whose
    /// first version was published as one.
    static func offer(releases: [Release], current: AppVersion, edition: AppEdition = .current) -> UpdateOffer? {
        let newer = releases
            .filter { $0.edition == edition.tag && !$0.draft && (!$0.prerelease || edition.tag != nil) && $0.appZip != nil }
            .compactMap { release in release.version.map { (release, $0) } }
            .filter { $0.1 > current }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
        return newer.isEmpty ? nil : UpdateOffer(current: current, releases: newer)
    }

    /// The hash in a `.sha256` file ("<64 hex digits>  <file name>"), lowercased.
    static func expectedChecksum(_ text: String) -> String? {
        guard let first = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let hash = first.lowercased()
        return hash.count == 64 && hash.allSatisfy(\.isHexDigit) ? hash : nil
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The same for a file, read a megabyte at a time.
    static func sha256(fileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// The release notes (Markdown, as written in the CHANGELOG) in blocks the window can show:
/// headings, list items and paragraphs, each with its inline Markdown (bold, code, links).
enum ReleaseNotes {
    enum Block: Equatable {
        case heading(String)
        case bullet(String)
        case paragraph(String)
    }

    static func blocks(_ markdown: String) -> [Block] {
        var blocks: [Block] = []
        var current: Block?
        func flush() {
            if let current { blocks.append(current) }
            current = nil
        }
        for rawLine in markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("#") {
                flush()
                blocks.append(.heading(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush()
                current = .bullet(String(line.dropFirst(2)))
            } else {
                switch current {
                case .bullet(let text): current = .bullet(text + " " + line)
                case .paragraph(let text): current = .paragraph(text + " " + line)
                case .heading, nil: current = .paragraph(line)
                }
            }
        }
        flush()
        return blocks
    }

    /// Inline Markdown of one block; the plain text when it cannot be read.
    static func attributed(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// How the app talks to GitHub (replaced by a stub in the tests).
protocol UpdateNetwork: Sendable {
    func data(from url: URL) async throws -> Data
    /// Downloads a file, reporting the fraction received (0...1) from time to time.
    /// Downloads `url` into a temporary file that the caller then owns (moves or deletes).
    func download(from url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL
}

enum UpdateError: LocalizedError, Equatable {
    case http(Int)
    case checksumMismatch
    case noDownloadsFolder
    case noVersion

    var errorDescription: String? {
        switch self {
        case .http(let status): trf("GitHub answered with status %d.", status)
        case .checksumMismatch: tr("The downloaded file does not match its published SHA-256 checksum, so it was not kept.")
        case .noDownloadsFolder: tr("The Downloads folder cannot be found.")
        case .noVersion: tr("This copy of the app has no version number (development build): there is nothing to compare.")
        }
    }
}

/// GitHub over HTTPS: the REST API for the releases, the release assets for the download.
struct GitHubNetwork: UpdateNetwork {
    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("SELPHY-CP1500-Print", forHTTPHeaderField: "User-Agent")
        if url.host == "api.github.com" {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        }
        return request
    }

    private static func check(_ response: URLResponse) throws {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw UpdateError.http(http.statusCode)
        }
    }

    func data(from url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request(url))
        try Self.check(response)
        return data
    }

    /// Straight to a file, by the system's downloader: the zip is never held in memory, and its
    /// progress comes from the bytes written.
    func download(from url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await FileDownload(progress: progress).run(request(url))
    }
}

/// One download to a temporary file, with its progress (URLSession's download task).
private final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    /// Guards the five below (the session calls from its own queue).
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var file: URL?
    private var failure: Error?
    private var task: URLSessionDownloadTask?
    private var isCancelled = false

    init(progress: @escaping @Sendable (Double) -> Void) {
        self.progress = progress
    }

    func run(_ request: URLRequest) async throws -> URL {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Cancelled before it began: a download that was never started has nothing to stop.
                let started = lock.withLock { () -> URLSessionDownloadTask? in
                    guard !isCancelled else { return nil }
                    self.continuation = continuation
                    task = session.downloadTask(with: request)
                    return task
                }
                if let started { started.resume() } else { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let running = lock.withLock { () -> URLSessionDownloadTask? in
                isCancelled = true
                return task
            }
            running?.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
    }

    /// The file given here is deleted when this returns: it is moved to a temporary file of our own.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            lock.withLock { failure = UpdateError.http(http.statusCode) }
            return
        }
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("update-\(UUID().uuidString).zip")
        do {
            try FileManager.default.moveItem(at: location, to: kept)
            lock.withLock { file = kept }
        } catch {
            lock.withLock { failure = error }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, file, failure) = lock.withLock {
            let taken = (self.continuation, self.file, self.failure)
            self.continuation = nil
            return taken
        }
        if let problem = failure ?? error {
            if let file { try? FileManager.default.removeItem(at: file) }
            continuation?.resume(throwing: problem)
        } else if let file {
            progress(1)
            continuation?.resume(returning: file)
        } else {
            continuation?.resume(throwing: URLError(.cannotCreateFile))
        }
    }
}

/// Looks for a newer release on GitHub and downloads it on request. Nothing is ever installed:
/// the zip goes to the Downloads folder and the user replaces the app.
@MainActor
@Observable
final class UpdateChecker {
    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case failed(String)
    }

    enum Download: Equatable {
        case none
        case running(Double)
        case finished(URL)
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var offer: UpdateOffer?
    private(set) var download: Download = .none
    let currentVersion: AppVersion?

    @ObservationIgnored private let edition: AppEdition
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let network: any UpdateNetwork
    @ObservationIgnored private let downloadsFolder: @MainActor () -> URL?
    @ObservationIgnored private let now: @MainActor () -> Date

    init(settings: AppSettings,
         currentVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
         edition: AppEdition = .current,
         network: any UpdateNetwork = GitHubNetwork(),
         downloadsFolder: @escaping @MainActor () -> URL? = { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first },
         now: @escaping @MainActor () -> Date = { Date() }) {
        self.settings = settings
        self.currentVersion = currentVersion.flatMap(AppVersion.init)
        self.edition = edition
        self.network = network
        self.downloadsFolder = downloadsFolder
        self.now = now
    }

    /// The automatic check, at launch: only when it is on, once a day, and never for a
    /// development build. True when the window should be shown (a newer release that the user
    /// has not chosen to skip).
    func checkIfDue() async -> Bool {
        guard settings.checkForUpdates, currentVersion != nil, status != .checking,
              UpdateCheck.isDue(lastCheck: settings.lastUpdateCheck, now: now()) else { return false }
        await check()
        guard status == .available, let offer else { return false }
        return offer.latestVersion.description != settings.skippedUpdateVersion
    }

    /// The check the user asks for (menu, Settings): a skipped release is shown again.
    func checkNow() async {
        guard status != .checking else { return }
        await check()
    }

    private func check() async {
        guard let currentVersion else {
            status = .failed(UpdateError.noVersion.localizedDescription)
            return
        }
        status = .checking
        do {
            let releases = try UpdateCheck.releases(from: try await network.data(from: UpdateCheck.releasesURL))
            settings.lastUpdateCheck = now()
            let found = UpdateCheck.offer(releases: releases, current: currentVersion, edition: edition)
            if found?.latest != offer?.latest { download = .none }
            offer = found
            status = found == nil ? .upToDate : .available
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// The newest release is not offered again by the automatic check.
    func skipOffer() {
        guard let offer else { return }
        settings.skippedUpdateVersion = offer.latestVersion.description
    }

    /// Downloads the newest release's zip to the Downloads folder (never over an existing file),
    /// after checking it against the published SHA-256 when there is one.
    func downloadOffer() async {
        guard let release = offer?.latest, let zip = release.appZip else { return }
        if case .running = download { return }
        download = .running(0)
        do {
            let file = try await network.download(from: zip.browserDownloadURL) { [weak self] fraction in
                Task { @MainActor in
                    guard let self, case .running = self.download else { return }
                    self.download = .running(fraction)
                }
            }
            // The temporary file goes away whatever happens next, unless it was moved into place.
            defer { try? FileManager.default.removeItem(at: file) }
            if let checksum = release.checksum {
                let text = String(decoding: try await network.data(from: checksum.browserDownloadURL), as: UTF8.self)
                let actual = try await Task.detached(priority: .userInitiated) { try UpdateCheck.sha256(fileAt: file) }.value
                guard let expected = UpdateCheck.expectedChecksum(text), expected == actual else {
                    throw UpdateError.checksumMismatch
                }
            }
            guard let folder = downloadsFolder() else { throw UpdateError.noDownloadsFolder }
            let baseName = (zip.name as NSString).deletingPathExtension
            let destination = ExportService.uniqueURL(in: folder, baseName: baseName, pathExtension: "zip")
            // Never over an existing file: moving fails if one is there.
            try FileManager.default.moveItem(at: file, to: destination)
            download = .finished(destination)
        } catch {
            download = .failed(error.localizedDescription)
        }
    }

    /// Shows an offer without asking GitHub (window snapshots).
    func present(_ offer: UpdateOffer) {
        self.offer = offer
        status = .available
        download = .none
    }
}
