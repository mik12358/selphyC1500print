import XCTest
@testable import SELPHYCP1500Print

@MainActor
final class AppSettingsTests: XCTestCase {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let name = "selphy-tests-\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: name)), name)
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-settings-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    func testDefaultsAndOutputFormatPersistence() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.outputFormat, .png, "PNG is the default")
        XCTAssertNil(settings.saveFolderBookmark)
        XCTAssertTrue(settings.reopenWork, "the list of the last session comes back unless turned off")
        settings.reopenWork = false
        settings.outputFormat = .jpeg
        settings.renderingIntent = .relativeColorimetric
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertFalse(reloaded.reopenWork)
        XCTAssertEqual(reloaded.outputFormat, .jpeg)
        XCTAssertEqual(reloaded.renderingIntent, .relativeColorimetric)
    }

    func testBuiltInProfileIsUsedUntilAnotherIsChosen() throws {
        let (defaults, suite) = try makeDefaults()
        let folder = try makeFolder()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let builtIn = folder.appendingPathComponent(BuiltInProfile.fileName)
        let chosen = folder.appendingPathComponent("other-paper.icc")
        try Data("built in".utf8).write(to: builtIn)
        try Data("chosen".utf8).write(to: chosen)

        // Outside the app bundle (as in these tests) there is no built-in profile.
        let bare = AppSettings(defaults: defaults, builtInProfile: nil)
        XCTAssertFalse(bare.hasProfile)
        XCTAssertNil(try bare.readProfile())
        XCTAssertEqual(bare.activeProfileName, "")

        let settings = AppSettings(defaults: defaults, builtInProfile: builtIn)
        XCTAssertTrue(settings.hasProfile, "the built-in profile needs no choice")
        XCTAssertTrue(settings.usesBuiltInProfile)
        XCTAssertEqual(settings.activeProfileName, "ICC-Profile165-CP1500c.icc")
        XCTAssertEqual(try settings.readProfile(), Data("built in".utf8))

        try settings.chooseProfile(at: chosen)
        XCTAssertFalse(settings.usesBuiltInProfile)
        XCTAssertEqual(settings.activeProfileName, "other-paper.icc")
        XCTAssertEqual(try AppSettings(defaults: defaults, builtInProfile: builtIn).readProfile(), Data("chosen".utf8),
                       "a chosen profile is remembered across launches and wins over the built-in one")

        settings.clearProfile()
        XCTAssertTrue(settings.usesBuiltInProfile, "forgetting the chosen profile goes back to the built-in one")
        XCTAssertEqual(try settings.readProfile(), Data("built in".utf8))
        XCTAssertEqual(BuiltInProfile.credit, "ICC profile provided by https://www.farbenwerk.com",
                       "the credit Farbenwerk asked for, word for word")
    }

    func testSaveFolderIsRememberedAcrossLaunches() throws {
        let (defaults, suite) = try makeDefaults()
        let folder = try makeFolder()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let settings = AppSettings(defaults: defaults)
        try settings.chooseSaveFolder(at: folder)
        XCTAssertEqual(settings.saveFolderDisplayName, folder.lastPathComponent)

        // A new launch (new settings object, same stored defaults) resolves the same folder.
        let reloaded = AppSettings(defaults: defaults)
        let resolved = try XCTUnwrap(try reloaded.resolveSaveFolderURL())
        XCTAssertEqual(resolved.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
        XCTAssertEqual(reloaded.saveFolderDisplayName, folder.lastPathComponent)

        // The remembered folder is usable for saving.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-copy-\(UUID().uuidString).png")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try ExportService.save(copies: [file], to: resolved).count, 1)

        reloaded.clearSaveFolder()
        XCTAssertNil(try reloaded.resolveSaveFolderURL())
        XCTAssertNil(AppSettings(defaults: defaults).saveFolderBookmark)
    }

    func testDeletedSaveFolderReportsAnError() throws {
        let (defaults, suite) = try makeDefaults()
        let folder = try makeFolder()
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        try settings.chooseSaveFolder(at: folder)
        try FileManager.default.removeItem(at: folder)
        // A bookmark to a deleted folder either fails to resolve or resolves to a missing folder;
        // saving must then fail cleanly instead of writing somewhere else.
        if let resolved = try? settings.resolveSaveFolderURL() {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-copy-\(UUID().uuidString).png")
            try Data("x".utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertThrowsError(try ExportService.save(copies: [file], to: resolved))
        }
    }

    func testPrintSettingsPersist() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.printFit, .fit, "never crop by default")
        XCTAssertFalse(settings.hidePrintNotice, "the notice is shown until the user silences it")
        XCTAssertFalse(settings.repeatEachPhoto, "the photos of the list share the sheets by default")
        settings.printFit = .fill
        settings.hidePrintNotice = true
        settings.repeatEachPhoto = true
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.printFit, .fill)
        XCTAssertTrue(reloaded.hidePrintNotice)
        XCTAssertTrue(reloaded.repeatEachPhoto)
        XCTAssertEqual(reloaded.photoPlacement, .fill)
        XCTAssertNil(reloaded.sheetSpacing.margin, "no margin until it is chosen")

        reloaded.photoPlacement = .margin
        reloaded.photoMargin = 12.5
        reloaded.photoMarginBelow = 4
        let again = AppSettings(defaults: defaults)
        XCTAssertEqual(again.photoPlacement, .margin)
        XCTAssertEqual(again.printFit, .fit, "with a margin the photo is never cropped")
        XCTAssertEqual(again.sheetSpacing.margin, PhotoMargin(millimetres: 12.5, extraBelow: 4))
        again.photoPlacement = .fit
        XCTAssertNil(again.sheetSpacing.margin)
        XCTAssertEqual(AppSettings(defaults: defaults).photoMargin, 12.5, "kept for the next time")
    }
}
