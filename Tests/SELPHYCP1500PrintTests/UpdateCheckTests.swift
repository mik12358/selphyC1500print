import Foundation
import XCTest
@testable import SELPHYCP1500Print

/// GitHub stand-in: fixed answers per URL, nothing on the network.
struct StubNetwork: UpdateNetwork {
    var answers: [URL: Data]

    func data(from url: URL) async throws -> Data {
        guard let data = answers[url] else { throw UpdateError.http(404) }
        return data
    }

    func download(from url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let data = try await data(from: url)
        progress(0.5)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("stub-download-\(UUID().uuidString).zip")
        try data.write(to: file)
        progress(1)
        return file
    }
}

/// Releases shaped like GitHub's answer (only the fields the app reads, plus some it ignores).
enum ReleaseFixtures {
    static let zip = Data("the new app".utf8)

    static func zipURL(_ version: String) -> URL {
        URL(string: "https://github.com/mik12358/selphyC1500print/releases/download/v\(version)/SELPHY-CP1500-Print-\(version)-macOS.zip")!
    }

    static func release(_ version: String, draft: Bool = false, prerelease: Bool = false, zip: Bool = true,
                        body: String = "Notes") -> [String: Any] {
        var assets: [[String: Any]] = []
        if zip {
            assets.append(["name": "SELPHY-CP1500-Print-\(version)-macOS.zip", "size": 12,
                           "browser_download_url": zipURL(version).absoluteString, "content_type": "application/zip"])
            assets.append(["name": "SELPHY-CP1500-Print-\(version)-macOS.zip.sha256", "size": 102,
                           "browser_download_url": zipURL(version).absoluteString + ".sha256"])
        }
        return ["tag_name": "v\(version)", "name": "v\(version)", "body": body, "draft": draft, "prerelease": prerelease,
                "html_url": "https://github.com/mik12358/selphyC1500print/releases/tag/v\(version)",
                "published_at": "2026-12-10T09:30:00Z", "assets": assets, "author": ["login": "someone"]]
    }

    static func json(_ releases: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: releases)
    }

    static func checksum(of data: Data, name: String = "x.zip") -> Data {
        Data("\(UpdateCheck.sha256(data))  \(name)\n".utf8)
    }
}

@MainActor
final class UpdateCheckTests: XCTestCase {
    private func makeSettings() throws -> (AppSettings, () -> Void) {
        let suite = "selphy-updates-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (AppSettings(defaults: defaults, builtInProfile: nil), { defaults.removePersistentDomain(forName: suite) })
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-updates-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    // MARK: Versions

    func testVersionsCompareByNumberNotByText() throws {
        let v = { (text: String) in try XCTUnwrap(AppVersion(text)) }
        XCTAssertLessThan(try v("1.0.1"), try v("1.0.2"))
        XCTAssertLessThan(try v("1.0.9"), try v("1.0.10"))
        XCTAssertLessThan(try v("1.0.2"), try v("1.1"))
        XCTAssertLessThan(try v("0.0.23"), try v("1.0.0"))
        XCTAssertEqual(try v("v1.0.2"), try v("1.0.2"))
        XCTAssertEqual(try v("1.0"), try v("1.0.0"), "missing parts count as 0")
        XCTAssertEqual(try v("1.2.0-beta"), try v("1.2.0"))
        XCTAssertEqual(try v("v1.0.2").description, "1.0.2")
        for bad in ["", "v", "abc", "1..2", "1.x", "-1.0", "1.2.3.4.5"] {
            XCTAssertNil(AppVersion(bad), bad)
        }
    }

    // MARK: Which releases are offered

    func testOnlyNewerFullReleasesWithTheAppAreOfferedNewestFirst() throws {
        let data = try ReleaseFixtures.json([
            ReleaseFixtures.release("1.2.0", draft: true),
            ReleaseFixtures.release("1.1.0", prerelease: true),
            ReleaseFixtures.release("1.0.3", zip: false),
            ReleaseFixtures.release("1.0.2"),
            ReleaseFixtures.release("1.0.10"),
            ReleaseFixtures.release("1.0.1"),
            ReleaseFixtures.release("1.0.0"),
            ReleaseFixtures.release("0.0.23", prerelease: true)
        ])
        let releases = try UpdateCheck.releases(from: data)
        XCTAssertEqual(releases.count, 8)
        let first = try XCTUnwrap(releases.first { $0.tagName == "v1.0.2" })
        XCTAssertEqual(first.appZip?.name, "SELPHY-CP1500-Print-1.0.2-macOS.zip")
        XCTAssertEqual(first.checksum?.name, "SELPHY-CP1500-Print-1.0.2-macOS.zip.sha256")
        XCTAssertNotNil(first.publishedAt)

        let offer = try XCTUnwrap(UpdateCheck.offer(releases: releases, current: try XCTUnwrap(AppVersion("1.0.1"))))
        XCTAssertEqual(offer.releases.map(\.tagName), ["v1.0.10", "v1.0.2"],
                       "no drafts, no pre-releases, none without the app, none already installed")
        XCTAssertEqual(offer.latestVersion.description, "1.0.10")
        XCTAssertNil(UpdateCheck.offer(releases: releases, current: try XCTUnwrap(AppVersion("1.0.10"))))
        XCTAssertNil(UpdateCheck.offer(releases: releases, current: try XCTUnwrap(AppVersion("2.0"))))
    }

    func testTheCheckIsDueOnceADay() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertTrue(UpdateCheck.isDue(lastCheck: nil, now: now))
        XCTAssertFalse(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        XCTAssertFalse(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-23 * 3600), now: now))
        XCTAssertTrue(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-24 * 3600), now: now))
        XCTAssertTrue(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(3600), now: now), "a clock set back")
    }

    func testChecksumFilesAreRead() {
        let hash = UpdateCheck.sha256(Data("abc".utf8))
        XCTAssertEqual(hash, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(UpdateCheck.expectedChecksum("\(hash.uppercased())  SELPHY.zip\n"), hash)
        XCTAssertNil(UpdateCheck.expectedChecksum(""))
        XCTAssertNil(UpdateCheck.expectedChecksum("nothex  SELPHY.zip"))
    }

    // MARK: Release notes

    func testReleaseNotesBecomeHeadingsItemsAndParagraphs() {
        let notes = """
        The Settings window fits the screen again: its settings are in three tabs.

        ### Fixed
        - **Settings window too tall** (owner, 2026-12-08): the one long form did not fit the screen. The
          settings are now in three tabs.
        * A second item with `code`.
        """
        XCTAssertEqual(ReleaseNotes.blocks(notes), [
            .paragraph("The Settings window fits the screen again: its settings are in three tabs."),
            .heading("Fixed"),
            .bullet("**Settings window too tall** (owner, 2026-12-08): the one long form did not fit the screen. The settings are now in three tabs."),
            .bullet("A second item with `code`.")
        ])
        XCTAssertEqual(String(ReleaseNotes.attributed("**Bold** and `code`").characters), "Bold and code")
        XCTAssertEqual(ReleaseNotes.blocks(""), [])
    }

    // MARK: The checker

    func testTheAutomaticCheckFollowsTheSettingTheDayAndTheSkippedVersion() async throws {
        let (settings, cleanUp) = try makeSettings()
        defer { cleanUp() }
        XCTAssertTrue(settings.checkForUpdates, "on by default")
        let network = StubNetwork(answers: [UpdateCheck.releasesURL: try ReleaseFixtures.json([
            ReleaseFixtures.release("1.0.2"), ReleaseFixtures.release("1.0.1")])])
        var clock = Date(timeIntervalSince1970: 2_000_000_000)
        let checker = UpdateChecker(settings: settings, currentVersion: "1.0.1", network: network, now: { clock })

        settings.checkForUpdates = false
        let whenOff = await checker.checkIfDue()
        XCTAssertFalse(whenOff)
        XCTAssertEqual(checker.status, .idle, "nothing asked while the option is off")
        XCTAssertNil(settings.lastUpdateCheck)

        settings.checkForUpdates = true
        let first = await checker.checkIfDue()
        XCTAssertTrue(first)
        XCTAssertEqual(checker.status, .available)
        XCTAssertEqual(checker.offer?.latestVersion.description, "1.0.2")
        XCTAssertEqual(settings.lastUpdateCheck, clock)

        clock += 3600
        let sameDay = await checker.checkIfDue()
        XCTAssertFalse(sameDay, "at most once a day")

        checker.skipOffer()
        XCTAssertEqual(settings.skippedUpdateVersion, "1.0.2")
        clock += 24 * 3600
        let skipped = await checker.checkIfDue()
        XCTAssertFalse(skipped, "a skipped version is not shown by the automatic check")
        await checker.checkNow()
        XCTAssertEqual(checker.status, .available, "but the check asked for shows it")

        // A development build (no version) never checks by itself.
        let development = UpdateChecker(settings: settings, currentVersion: nil, network: network, now: { clock + 48 * 3600 })
        let dev = await development.checkIfDue()
        XCTAssertFalse(dev)
        await development.checkNow()
        XCTAssertEqual(development.status, .failed(UpdateError.noVersion.localizedDescription))
    }

    func testUpToDateAndFailures() async throws {
        let (settings, cleanUp) = try makeSettings()
        defer { cleanUp() }
        let current = UpdateChecker(settings: settings, currentVersion: "1.0.2", network: StubNetwork(answers: [
            UpdateCheck.releasesURL: try ReleaseFixtures.json([ReleaseFixtures.release("1.0.2")])]))
        await current.checkNow()
        XCTAssertEqual(current.status, .upToDate)
        XCTAssertNil(current.offer)

        let offline = UpdateChecker(settings: settings, currentVersion: "1.0.1", network: StubNetwork(answers: [:]))
        await offline.checkNow()
        XCTAssertEqual(offline.status, .failed(UpdateError.http(404).localizedDescription))

        let garbled = UpdateChecker(settings: settings, currentVersion: "1.0.1",
                                    network: StubNetwork(answers: [UpdateCheck.releasesURL: Data("<html>".utf8)]))
        await garbled.checkNow()
        guard case .failed = garbled.status else { return XCTFail("\(garbled.status)") }
    }

    func testTheChecksumOfAFileIsReadInPiecesAndMatchesTheWholeData() throws {
        var data = Data(count: (1 << 20) * 2 + 12345)
        for index in data.indices { data[index] = UInt8(truncatingIfNeeded: index &* 31 &+ 7) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("checksum-\(UUID().uuidString).bin")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try UpdateCheck.sha256(fileAt: file), UpdateCheck.sha256(data))
    }

    func testTheDownloadIsVerifiedAndNeverOverwritesAFile() async throws {
        let (settings, cleanUp) = try makeSettings()
        let folder = try makeFolder()
        defer {
            cleanUp()
            try? FileManager.default.removeItem(at: folder)
        }
        let zipURL = ReleaseFixtures.zipURL("1.0.2")
        var answers = [UpdateCheck.releasesURL: try ReleaseFixtures.json([ReleaseFixtures.release("1.0.2")]),
                       zipURL: ReleaseFixtures.zip,
                       URL(string: zipURL.absoluteString + ".sha256")!: ReleaseFixtures.checksum(of: ReleaseFixtures.zip)]
        let existing = folder.appendingPathComponent("SELPHY-CP1500-Print-1.0.2-macOS.zip")
        try Data("already here".utf8).write(to: existing)

        let checker = UpdateChecker(settings: settings, currentVersion: "1.0.1", network: StubNetwork(answers: answers),
                                    downloadsFolder: { folder })
        await checker.checkNow()
        await checker.downloadOffer()
        let saved = folder.appendingPathComponent("SELPHY-CP1500-Print-1.0.2-macOS 2.zip")
        XCTAssertEqual(checker.download, .finished(saved))
        XCTAssertEqual(try Data(contentsOf: saved), ReleaseFixtures.zip)
        XCTAssertEqual(try Data(contentsOf: existing), Data("already here".utf8), "an existing file is never replaced")

        // A file that does not match its checksum is not kept.
        answers[zipURL] = Data("tampered".utf8)
        let tampered = UpdateChecker(settings: settings, currentVersion: "1.0.1", network: StubNetwork(answers: answers),
                                     downloadsFolder: { folder })
        await tampered.checkNow()
        await tampered.downloadOffer()
        XCTAssertEqual(tampered.download, .failed(UpdateError.checksumMismatch.localizedDescription))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    /// Given up before it began: no request is made, and nothing is raised.
    func testADownloadCancelledBeforeItBeginsEnds() async throws {
        let address = try XCTUnwrap(URL(string: "http://127.0.0.1:9/nothing.zip"))
        let download = Task { () -> URL in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await GitHubNetwork().download(from: address) { _ in }
        }
        do {
            _ = try await download.value
            XCTFail("it was cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }
}
