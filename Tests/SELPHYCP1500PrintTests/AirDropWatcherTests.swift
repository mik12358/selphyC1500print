import XCTest
@testable import SELPHYCP1500Print

/// Settings > AirDrop: the watched folder hands over only the photos AirDrop delivered after the
/// watch started, once each and once complete; nothing else, and nothing is touched.
@MainActor
final class AirDropWatcherTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-airdrop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @discardableResult
    private func write(_ name: String, in folder: URL, _ content: String = "photo") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        return url
    }

    /// Files whose name starts with "air" stand for what AirDrop delivered.
    private func watcher(_ folder: URL) -> AirDropWatcher {
        AirDropWatcher(folder: folder, deliveredByAirDrop: { $0.lastPathComponent.hasPrefix("air") })
    }

    func testOnlyNewCompletePhotosFromAirDropAreHandedOverOnce() throws {
        let downloads = try folder()
        try write("air-before.jpg", in: downloads)
        var watch = watcher(downloads)
        XCTAssertEqual(watch.scan(), [], "what was already there is left alone")
        let photo = try write("air-IMG_1.heic", in: downloads)
        try write("browser.jpg", in: downloads)
        try write("air-notes.txt", in: downloads)
        try write("air-partial.jpg.download", in: downloads)
        XCTAssertEqual(watch.scan(), [], "a new file waits one scan, until its size stops changing")
        XCTAssertEqual(watch.scan().map(\.lastPathComponent), [photo.lastPathComponent])
        XCTAssertEqual(watch.scan(), [], "once each")
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path), "nothing is moved or deleted")
    }

    func testAPhotoStillBeingWrittenWaits() throws {
        let downloads = try folder()
        var watch = watcher(downloads)
        let photo = try write("air-big.jpg", in: downloads, "part")
        XCTAssertEqual(watch.scan(), [])
        try Data("part and the rest".utf8).write(to: photo)
        XCTAssertEqual(watch.scan(), [], "it grew")
        XCTAssertEqual(watch.scan().map(\.lastPathComponent), [photo.lastPathComponent])
    }

    /// As on the owner's Mac: AirDrop creates the photo empty and unmarked, then fills and marks
    /// it. A new photo first seen empty is followed however long it takes, until it is complete
    /// and marked.
    func testAPhotoFirstSeenEmptyIsFollowedUntilCompleteAndMarked() throws {
        let downloads = try folder()
        var marked = false
        var watch = AirDropWatcher(folder: downloads, deliveredByAirDrop: { _ in marked })
        let start = Date()
        let photo = try write("IMG_4543.heic", in: downloads, "")
        try write("notes.txt", in: downloads, "")
        XCTAssertEqual(watch.scan(now: start), [])
        XCTAssertEqual(watch.scan(now: start + 2), [], "empty: waited for")
        XCTAssertEqual(watch.scan(now: start + 600), [], "for as long as it takes")
        try Data("the whole photo".utf8).write(to: photo)
        XCTAssertEqual(watch.scan(now: start + 602), [], "it grew")
        XCTAssertEqual(watch.scan(now: start + 604), [], "complete, not marked yet")
        XCTAssertEqual(watch.scan(now: start + 1200), [], "still followed, past the wait for other photos")
        marked = true
        XCTAssertEqual(watch.scan(now: start + 1202).map(\.lastPathComponent), ["IMG_4543.heic"], "complete and marked")
        XCTAssertEqual(watch.scan(now: start + 1204), [])
    }

    /// A photo that appears whole needs the AirDrop mark, which can come a moment later.
    func testAPhotoThatAppearsWholeWaitsForTheMark() throws {
        let downloads = try folder()
        var marked = false
        var watch = AirDropWatcher(folder: downloads, deliveredByAirDrop: { _ in marked })
        let start = Date()
        try write("IMG_1.jpg", in: downloads)
        XCTAssertEqual(watch.scan(now: start), [])
        XCTAssertEqual(watch.scan(now: start + 2), [], "complete but not marked yet: looked at again")
        marked = true
        XCTAssertEqual(watch.scan(now: start + 4).map(\.lastPathComponent), ["IMG_1.jpg"])
    }

    func testAPhotoNeverMarkedIsLeftAloneAfterTheWait() throws {
        let downloads = try folder()
        var watch = watcher(downloads)
        let start = Date()
        try write("browser.jpg", in: downloads)
        XCTAssertEqual(watch.scan(now: start), [])
        XCTAssertEqual(watch.scan(now: start + 2), [])
        XCTAssertEqual(watch.scan(now: start + AirDropWatcher.markWait), [], "left alone, never handed over")
        XCTAssertEqual(watch.seenCount, 1)
    }

    func testPhotosReceivedTogetherInAFolderAreFound() throws {
        let downloads = try folder()
        var watch = watcher(downloads)
        let group = downloads.appendingPathComponent("AirDrop items", isDirectory: true)
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        try write("air-2.jpg", in: group)
        try write("air-1.jpg", in: group)
        _ = watch.scan()
        XCTAssertEqual(watch.scan().map(\.lastPathComponent), ["air-1.jpg", "air-2.jpg"])
    }

    /// A folder of old photos is listed only once it changes: its photos were there all along.
    func testPhotosAlreadyInAFolderChangedLaterAreNotNew() throws {
        let downloads = try folder()
        let album = downloads.appendingPathComponent("Holiday", isDirectory: true)
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
        try write("air-old.jpg", in: album)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: album.path)
        var watch = AirDropWatcher(folder: downloads, started: Date(timeIntervalSinceNow: 60), deliveredByAirDrop: { _ in true })
        XCTAssertEqual(watch.seenCount, 0, "not listed at the start")
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: album.path)
        XCTAssertEqual(watch.scan(), [])
        XCTAssertEqual(watch.scan(), [])
        XCTAssertFalse(watch.isDeciding)
    }

    func testWhatIsInAFolderThatAnswersLateIsNotNew() throws {
        let parent = try folder()
        let late = parent.appendingPathComponent("Disk", isDirectory: true)
        var watch = watcher(late)
        XCTAssertEqual(watch.scan(), [])
        XCTAssertFalse(watch.lastScanReadable)
        try FileManager.default.createDirectory(at: late, withIntermediateDirectories: true)
        try write("air-old.jpg", in: late)
        XCTAssertEqual(watch.scan(), [])
        XCTAssertEqual(watch.scan(), [], "it was there when the folder came back")
        try write("air-new.jpg", in: late)
        XCTAssertEqual(watch.scan(), [])
        XCTAssertEqual(watch.scan().map(\.lastPathComponent), ["air-new.jpg"])
    }

    func testAFolderThatGoesAwayIsReportedUnreadable() throws {
        let watched = try folder()
        var watcher = AirDropWatcher(folder: watched, deliveredByAirDrop: { _ in true })
        XCTAssertEqual(watcher.scan(), [])
        XCTAssertTrue(watcher.lastScanReadable)
        try FileManager.default.removeItem(at: watched)
        XCTAssertNil(AirDropWatcher.listing(of: watched))
        XCTAssertEqual(watcher.scan(), [])
        XCTAssertFalse(watcher.lastScanReadable)
    }

    func testTheFolderIsListedOnlyWhenSomethingChangedOrIsArriving() throws {
        let start = Date()
        XCTAssertFalse(AirDropWatcher.shouldScan(changed: false, deciding: false, lastScan: start, now: start.addingTimeInterval(2)))
        XCTAssertTrue(AirDropWatcher.shouldScan(changed: true, deciding: false, lastScan: start, now: start.addingTimeInterval(2)))
        XCTAssertTrue(AirDropWatcher.shouldScan(changed: false, deciding: true, lastScan: start, now: start.addingTimeInterval(2)))
        XCTAssertTrue(AirDropWatcher.shouldScan(changed: false, deciding: false, lastScan: start,
                                                now: start.addingTimeInterval(AirDropWatcher.safetyInterval)), "the safety check")

        let watched = try folder()
        let changes = FolderChanges(folder: watched)
        XCTAssertTrue(changes.isWatching)
        XCTAssertTrue(changes.consume(), "the first check always lists the folder")
        XCTAssertFalse(changes.consume())
        try Data("x".utf8).write(to: watched.appendingPathComponent("new.jpg"))
        var noticed = false
        for _ in 0..<40 where !noticed {
            Thread.sleep(forTimeInterval: 0.05)
            noticed = changes.consume()
        }
        XCTAssertTrue(noticed, "a new file is noticed")
        XCTAssertTrue(FolderChanges(folder: watched.appendingPathComponent("missing")).consume(), "not watchable: always listed")
    }

    func testAFileBeingDecidedKeepsTheWatchLooking() throws {
        let watched = try folder()
        var watcher = AirDropWatcher(folder: watched, deliveredByAirDrop: { _ in true })
        XCTAssertFalse(watcher.isDeciding)
        let photo = watched.appendingPathComponent("IMG_1.jpg")
        FileManager.default.createFile(atPath: photo.path, contents: Data())
        _ = watcher.scan()
        XCTAssertTrue(watcher.isDeciding, "an empty photo is an AirDrop transfer in progress")
        try FileManager.default.removeItem(at: photo)
        _ = watcher.scan()
        XCTAssertFalse(watcher.isDeciding, "a file that went away is no longer waited for")
    }

    func testTheQuarantineAgentTellsAirDropFromOtherDownloads() {
        XCTAssertTrue(AirDropWatcher.isFromAirDrop(quarantine: "0081;6571a3c2;sharingd;3F2504E0-4F89-11D3-9A0C-0305E82C3301"))
        XCTAssertTrue(AirDropWatcher.isFromAirDrop(quarantine: "0082;6571a3c2;AirDrop;"))
        XCTAssertFalse(AirDropWatcher.isFromAirDrop(quarantine: "0083;6571a3c2;Safari;3F2504E0-4F89-11D3-9A0C-0305E82C3301"))
        XCTAssertFalse(AirDropWatcher.isFromAirDrop(quarantine: "0083;6571a3c2"))
        XCTAssertFalse(AirDropWatcher.isFromAirDrop(quarantine: nil))
    }

    func testAFileWithoutQuarantineIsNotFromAirDrop() throws {
        let file = try write("IMG_3.jpg", in: try folder())
        XCTAssertNil(AirDropWatcher.quarantine(of: file))
        XCTAssertFalse(AirDropWatcher.isFromAirDrop(file))
    }

    func testTheOptionIsRememberedAndCanBeTurnedOff() throws {
        let suite = "selphy-airdrop-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let downloads = try folder()
        let settings = AppSettings(defaults: defaults)
        XCTAssertNil(settings.airDropFolderBookmark, "off by default")
        XCTAssertNil(try settings.airDropFolder())
        try settings.chooseAirDropFolder(at: downloads)
        XCTAssertEqual(settings.airDropFolderChanges, 1)
        XCTAssertEqual(try settings.airDropFolder()?.standardizedFileURL.resolvingSymlinksInPath(),
                       downloads.standardizedFileURL.resolvingSymlinksInPath())
        _ = try settings.airDropFolder()
        XCTAssertEqual(settings.airDropFolderChanges, 1, "opening the folder (and renewing its bookmark) does not restart the watch")
        XCTAssertNotNil(AppSettings(defaults: defaults).airDropFolderBookmark, "remembered")
        settings.clearAirDropFolder()
        XCTAssertEqual(settings.airDropFolderChanges, 2)
        XCTAssertNil(settings.airDropFolderBookmark)
        XCTAssertNil(AppSettings(defaults: defaults).airDropFolderBookmark)
    }

    /// Deleted and sent again: the photo has the same name, and is new.
    func testAPhotoDeletedAndReceivedAgainIsHandedOverAgain() throws {
        let downloads = try folder()
        let photo = try write("air-IMG_1.heic", in: downloads)
        var watch = watcher(downloads)
        XCTAssertEqual(watch.scan(), [], "there before")
        for _ in 0..<2 {
            try FileManager.default.removeItem(at: photo)
            XCTAssertEqual(watch.scan(), [])
            XCTAssertEqual(watch.seenCount, 0)
            try write("air-IMG_1.heic", in: downloads)
            XCTAssertEqual(watch.scan(), [])
            XCTAssertEqual(watch.scan().map(\.lastPathComponent), ["air-IMG_1.heic"])
            XCTAssertEqual(watch.scan(), [], "once each time")
        }
    }

    /// A folder not changed lately is not listed: its photos are still there, and not new when it changes.
    func testPhotosInAFolderNoLongerListedAreNotNewLater() throws {
        let downloads = try folder()
        let group = downloads.appendingPathComponent("AirDrop items", isDirectory: true)
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        try write("air-1.jpg", in: group)
        var watch = watcher(downloads)
        XCTAssertEqual(watch.seenCount, 1)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: group.path)
        XCTAssertEqual(watch.scan(), [])
        XCTAssertEqual(watch.seenCount, 1)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: group.path)
        XCTAssertEqual(watch.scan(), [])
        XCTAssertEqual(watch.scan(), [])
    }
}
