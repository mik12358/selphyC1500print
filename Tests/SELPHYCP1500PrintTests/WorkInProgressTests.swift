import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import SELPHYCP1500Print

/// The list of photos kept between launches (1.4): what comes back, what does not, and what is
/// left on disk. Every test has its own folders and settings.
@MainActor
final class WorkInProgressTests: XCTestCase {
    private struct Place {
        var folder: URL
        var settings: AppSettings
        var file: URL { folder.appendingPathComponent("Work in progress.json") }
        var received: URL { folder.appendingPathComponent("Received", isDirectory: true) }
        var downloads: URL { folder.appendingPathComponent("Originals", isDirectory: true) }
        var immich: URL { folder.appendingPathComponent("Immich originals", isDirectory: true) }

        /// The app opened: a new object that reads the file, as at launch.
        @MainActor func open(startEmpty: Bool = false) -> WorkInProgress {
            WorkInProgress(settings: settings, file: file, receivedFolder: received, downloadFolder: downloads,
                           immichFolder: immich, startEmpty: startEmpty)
        }

        func photo(_ name: String, in folder: URL? = nil) throws -> URL {
            let url = (folder ?? self.folder).appendingPathComponent(name)
            try Data("photo \(name)".utf8).write(to: url)
            return url
        }

        /// The names of the photos found again, wherever macOS says the temporary folder is.
        func names(_ restored: WorkInProgress.Restored) -> [String] { restored.snapshot.photos.map(\.url.lastPathComponent) }
        var isWritten: Bool { FileManager.default.fileExists(atPath: file.path) }
    }

    private func makePlace() throws -> Place {
        let suite = "selphy-work-\(UUID().uuidString)"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let place = Place(folder: folder, settings: AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))))
        for url in [place.folder, place.received, place.downloads, place.immich] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return place
    }

    /// A first session with these photos, closed (what is waiting is written at quitting).
    private func leave(_ snapshot: WorkSnapshot, in place: Place) async {
        let work = place.open()
        _ = await work.restore()
        work.note(snapshot)
        work.writeNow()
    }

    func testEverythingOfTheListComesBack() async throws {
        let place = try makePlace()
        let a = try place.photo("a.jpg"), b = try place.photo("b.jpg"), c = try place.photo("c.jpg")
        let test = TestSheet(kind: .both, versions: TestSheet.versions(.both, around: PhotoAdjustments([.exposure: -3])),
                             made: Date(timeIntervalSince1970: 1_800_000_000), intent: "perceptual", profile: "p.icc")
        var snapshot = WorkSnapshot()
        snapshot.photos = [WorkSnapshot.Photo(url: a, caption: "Estate", place: "Roma"),
                           WorkSnapshot.Photo(url: b, frame: .holly, crop: CropPosition(x: 0.2, y: 0.9),
                                              adjustments: PhotoAdjustments([.exposure: -3, .vibrance: 40]), testSheet: test),
                           WorkSnapshot.Photo(url: c, frame: .plain, isLeftOut: true)]
        snapshot.selected = b
        snapshot.arrangement = SheetArrangement(places: [c, nil, a, b], perSheet: 2)
        await leave(snapshot, in: place)

        let restored = await place.open().restore()
        XCTAssertEqual(restored.missing, 0)
        XCTAssertEqual(place.names(restored), ["a.jpg", "b.jpg", "c.jpg"])
        let photos = restored.snapshot.photos
        XCTAssertEqual(photos.map(\.caption), ["Estate", "", ""])
        XCTAssertEqual(photos.map(\.place), ["Roma", "", ""])
        XCTAssertEqual(photos.map(\.frame), [nil, .holly, .plain])
        XCTAssertEqual(photos.map(\.isLeftOut), [false, false, true])
        XCTAssertEqual(photos.map(\.crop), [nil, CropPosition(x: 0.2, y: 0.9), nil])
        XCTAssertEqual(photos.map(\.testSheet), [nil, test, nil])
        XCTAssertEqual(photos.map(\.adjustments), [.none, PhotoAdjustments([.exposure: -3, .vibrance: 40]), .none])
        XCTAssertEqual(restored.snapshot.selected?.lastPathComponent, "b.jpg")
        XCTAssertEqual(restored.snapshot.arrangement.places.map { $0?.lastPathComponent }, ["c.jpg", nil, "a.jpg", "b.jpg"], "empty places too")
        XCTAssertEqual(restored.snapshot.arrangement.perSheet, 2)
        XCTAssertFalse(restored.snapshot.arrangement.hasOwnCounts)
    }

    /// The number of photos chosen for one sheet, of copies for one photo; an unreasonable one in the file is dropped.
    /// A photo of the last session opened again from the Finder while the list comes back keeps what was typed for it.
    func testAPhotoOpenedAgainMeanwhileKeepsWhatBelongsToIt() {
        let a = URL(fileURLWithPath: "/p/a.jpg"), b = URL(fileURLWithPath: "/p/b.jpg")
        let first = WorkSnapshot.Photo(url: a, caption: "Orcia", place: "Siena", frame: .polaroid, crop: CropPosition(x: 0.2, y: 0.5), isLeftOut: true,
                                       copiesPerSheet: .four)
        let second = WorkSnapshot.Photo(url: b, caption: "Pienza", isLeftOut: true)
        let snapshot = WorkSnapshot(photos: [first, second])
        XCTAssertEqual(snapshot.photos(returningTo: []), [first, second])
        var printed = first
        printed.isLeftOut = false
        XCTAssertEqual(snapshot.photos(returningTo: [a]), [printed, second], "all of it, and printed: it was just opened")
        XCTAssertEqual(snapshot.photos(returningTo: [a, b]).map(\.caption), ["Orcia", "Pienza"])
    }

    func testTheNumbersOfTheSheetsComeBack() async throws {
        let place = try makePlace()
        let a = try place.photo("a.jpg"), b = try place.photo("b.jpg"), c = try place.photo("c.jpg")
        var snapshot = WorkSnapshot()
        snapshot.photos = [WorkSnapshot.Photo(url: a), WorkSnapshot.Photo(url: b, copiesPerSheet: .four), WorkSnapshot.Photo(url: c)]
        snapshot.arrangement = SheetArrangement(places: [a, nil, b, c], perSheet: 2, ownCounts: [nil, 1, 1])
        await leave(snapshot, in: place)
        let restored = await place.open().restore()
        XCTAssertEqual(restored.snapshot.arrangement.sheets.map { $0.map { $0?.lastPathComponent } }, [["a.jpg", nil], ["b.jpg"], ["c.jpg"]])
        XCTAssertEqual(restored.snapshot.arrangement.ownCounts, [nil, 1, 1])
        XCTAssertEqual(restored.snapshot.photos.map(\.copiesPerSheet), [nil, .four, nil])
        // In list order only the numbers are kept: that of a photo deleted since does not pass to the next one.
        snapshot.arrangement = SheetArrangement(places: [], perSheet: 2, ownCounts: [1])
        await leave(snapshot, in: place)
        let same = await place.open().restore()
        XCTAssertEqual(same.snapshot.arrangement.ownCounts, [1])
        try FileManager.default.removeItem(at: a)
        let fewer = await place.open().restore()
        XCTAssertEqual(fewer.missing, 1)
        XCTAssertFalse(fewer.snapshot.arrangement.hasOwnCounts)
        XCTAssertFalse(SheetArrangement(places: [a, b], perSheet: 2, ownCounts: [5]).hasOwnCounts)
        // Nor does that of a photo already gone when the list is written, which cannot be kept.
        snapshot.arrangement = SheetArrangement(places: [], perSheet: 2, ownCounts: [1])
        await leave(snapshot, in: place)
        let written = await place.open().restore()
        XCTAssertEqual(place.names(written), ["b.jpg", "c.jpg"])
        XCTAssertFalse(written.snapshot.arrangement.hasOwnCounts)
    }

    func testAMovedPhotoIsFollowedAndADeletedOneIsLeftOut() async throws {
        let place = try makePlace()
        let kept = try place.photo("kept.jpg"), moved = try place.photo("moved.jpg"), deleted = try place.photo("deleted.jpg")
        var snapshot = WorkSnapshot()
        snapshot.photos = [deleted, kept, moved].map { WorkSnapshot.Photo(url: $0, caption: $0.lastPathComponent) }
        snapshot.selected = deleted
        snapshot.arrangement = SheetArrangement(places: [deleted, moved, kept, nil], perSheet: 4)
        await leave(snapshot, in: place)
        try FileManager.default.moveItem(at: moved, to: place.folder.appendingPathComponent("renamed.jpg"))
        try FileManager.default.removeItem(at: deleted)

        let restored = await place.open().restore()
        XCTAssertEqual(restored.missing, 1)
        XCTAssertEqual(place.names(restored), ["kept.jpg", "renamed.jpg"])
        XCTAssertEqual(restored.snapshot.photos.map(\.caption), ["kept.jpg", "moved.jpg"], "each keeps what was typed for it")
        XCTAssertNil(restored.snapshot.selected)
        XCTAssertEqual(restored.snapshot.arrangement.places.map { $0?.lastPathComponent }, [nil, "renamed.jpg", "kept.jpg", nil])
    }

    func testAPhotoInTheTrashIsLeftOut() async throws {
        let place = try makePlace()
        let trash = place.folder.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let photo = try place.photo("old.jpg")
        await leave(WorkSnapshot(photos: [WorkSnapshot.Photo(url: photo)]), in: place)
        try FileManager.default.moveItem(at: photo, to: trash.appendingPathComponent("old.jpg"))
        let restored = await place.open().restore()
        XCTAssertEqual(restored.missing, 1)
        XCTAssertEqual(restored.snapshot.photos, [])
    }

    /// The app's own copies (received, or downloaded from PhotoPrism) are known by name: those in
    /// the list survive the cleaning at launch, the others go.
    func testTheAppsOwnCopiesInTheListSurviveTheCleaningAtLaunch() async throws {
        let place = try makePlace()
        let received = try place.photo("shared.jpg", in: place.received), original = try place.photo("raw.jpg", in: place.downloads)
        _ = try place.photo("printed.jpg", in: place.received)
        _ = try place.photo("printed.jpg", in: place.downloads)
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        await leave(WorkSnapshot(photos: [WorkSnapshot.Photo(url: received),
                                          WorkSnapshot.Photo(url: original, photoPrism: "p-raw", date: date)]), in: place)
        let saved = try JSONDecoder().decode(SavedWork.self, from: Data(contentsOf: place.file))
        XCTAssertEqual(saved.photos.map(\.received), ["shared.jpg", nil])
        XCTAssertEqual(saved.photos.map(\.downloaded), [nil, "raw.jpg"])

        let work = place.open()
        XCTAssertEqual(work.keptReceived, ["shared.jpg"])
        XCTAssertEqual(work.keptDownloads, ["raw.jpg"])
        let inbox = IncomingPhotos(folder: place.received)
        inbox.keptAtLaunch = work.keptReceived
        inbox.clearFolder()
        let library = PhotoServerLibrary(service: .photoPrism, settings: place.settings, secrets: MemorySecrets(), session: FakePhotoPrism.session(),
                                        cacheFolder: place.folder.appendingPathComponent("PhotoPrism"))
        XCTAssertNoThrow(library.clearDownloads(keeping: work.keptDownloads), "a folder not there yet")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place.received.path), ["shared.jpg"])
        let restored = await work.restore()
        XCTAssertEqual(place.names(restored), ["shared.jpg", "raw.jpg"])
        XCTAssertEqual(restored.snapshot.photos.last?.photoPrism, "p-raw")
        XCTAssertEqual(restored.snapshot.photos.last?.date, date)
    }

    func testAnImmichOriginalIsFoundAgainInItsOwnFolder() async throws {
        let place = try makePlace()
        let photoPrism = try place.photo("same.jpg", in: place.downloads), immich = try place.photo("same.jpg", in: place.immich)
        await leave(WorkSnapshot(photos: [WorkSnapshot.Photo(url: photoPrism, photoPrism: "p"), WorkSnapshot.Photo(url: immich, immich: "i")]), in: place)
        let work = place.open()
        XCTAssertEqual(work.keptDownloads, ["same.jpg"])
        XCTAssertEqual(work.keptImmichDownloads, ["same.jpg"])
        let restored = await work.restore()
        XCTAssertEqual(restored.missing, 0)
        XCTAssertEqual(restored.snapshot.photos.map(\.photoPrism), ["p", nil])
        XCTAssertEqual(restored.snapshot.photos.map(\.immich), [nil, "i"])
        XCTAssertEqual(restored.snapshot.photos.last?.url.deletingLastPathComponent().lastPathComponent, "Immich originals")
    }

    func testTurnedOffOrShiftHeldStartsEmpty() async throws {
        let place = try makePlace()
        let photo = try place.photo("a.jpg")
        let snapshot = WorkSnapshot(photos: [WorkSnapshot.Photo(url: photo)])
        await leave(snapshot, in: place)
        XCTAssertTrue(place.isWritten)

        let empty = place.open(startEmpty: true)
        XCTAssertEqual(empty.keptReceived, [])
        let nothing = await empty.restore()
        XCTAssertEqual(nothing, WorkInProgress.Restored())
        XCTAssertTrue(place.isWritten, "only the next change replaces the file")

        // Turned off: nothing comes back, and nothing is left on disk.
        place.settings.reopenWork = false
        let off = place.open()
        let none = await off.restore()
        XCTAssertEqual(none, WorkInProgress.Restored())
        off.note(snapshot)
        off.writeNow()
        XCTAssertFalse(place.isWritten)
    }

    func testAnEmptyListLeavesNoFileAndADamagedFileIsAnEmptyList() async throws {
        let place = try makePlace()
        let photo = try place.photo("a.jpg")
        await leave(WorkSnapshot(photos: [WorkSnapshot.Photo(url: photo)]), in: place)
        await leave(WorkSnapshot(), in: place)
        XCTAssertFalse(place.isWritten)
        for damaged in ["{ not json", #"{"version":99,"photos":[],"places":[],"perSheet":1}"#,
                        #"{"version":1,"photos":[{"received":"../../secret.jpg"}],"places":[7],"perSheet":0}"#] {
            try Data(damaged.utf8).write(to: place.file)
            let restored = await place.open().restore()
            XCTAssertEqual(restored.snapshot.photos, [], damaged)
        }
    }

    func testNothingIsWrittenBeforeTheListIsBackAndChangesAreWrittenByThemselves() async throws {
        let place = try makePlace()
        let a = try place.photo("a.jpg"), b = try place.photo("b.jpg")
        await leave(WorkSnapshot(photos: [WorkSnapshot.Photo(url: a)]), in: place)
        let before = try Data(contentsOf: place.file)
        let work = place.open()
        // The window opens empty and says so: the list of the last session must not be lost.
        work.note(WorkSnapshot())
        work.writeNow()
        XCTAssertEqual(try Data(contentsOf: place.file), before)
        _ = await work.restore()
        work.note(WorkSnapshot(photos: [WorkSnapshot.Photo(url: b)]))
        let end = Date().addingTimeInterval(10)
        while Date() < end, (try? Data(contentsOf: place.file)) == before { try await Task.sleep(for: .milliseconds(50)) }
        let restored = await place.open().restore()
        XCTAssertEqual(place.names(restored), ["b.jpg"], "written without quitting")
    }

    func testTheListIsKnownForAWindowOpenedAgain() async throws {
        let place = try makePlace()
        let a = try place.photo("a.jpg"), b = try place.photo("b.jpg")
        await leave(WorkSnapshot(photos: [WorkSnapshot.Photo(url: a, caption: "Estate")]), in: place)
        let work = place.open()
        XCTAssertEqual(work.current, WorkSnapshot())
        let restored = await work.restore()
        XCTAssertEqual(work.current, restored.snapshot)
        let changed = WorkSnapshot(photos: [WorkSnapshot.Photo(url: b)], selected: b)
        work.note(changed)
        XCTAssertEqual(work.current, changed, "at once, before it is written")
    }

    /// The window closed while the photos are being looked for: they are not given up.
    func testTheListComesBackAlsoWhenTheWindowIsClosedMeanwhile() async throws {
        let place = try makePlace()
        let photos = try (0..<30).map { WorkSnapshot.Photo(url: try place.photo("\($0).jpg")) }
        await leave(WorkSnapshot(photos: photos), in: place)
        let work = place.open()
        let opening = Task { await work.restore() }
        opening.cancel()
        let restored = await opening.value
        XCTAssertEqual(restored.snapshot.photos.count, 30)
        XCTAssertEqual(work.current.photos.count, 30)
        XCTAssertTrue(work.isRestored)
    }
}
