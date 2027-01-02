import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import XCTest
@testable import SELPHYCP1500Print

@MainActor
final class WindowTests: XCTestCase {
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    func writeImage(named name: String, in folder: URL, width: Int = 1200, height: Int = 800, hue: CGFloat = 0.55,
                    type: UTType = .png) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let sky = try XCTUnwrap(CGGradient(colorsSpace: sRGB, colors: [
            NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).cgColor,
            NSColor(hue: hue + 0.08, saturation: 0.25, brightness: 1, alpha: 1).cgColor] as CFArray, locations: [0, 1]))
        context.drawLinearGradient(sky, start: CGPoint(x: 0, y: height), end: .zero, options: [])
        context.setFillColor(NSColor(hue: 0.33, saturation: 0.6, brightness: 0.5, alpha: 1).cgColor)
        context.move(to: CGPoint(x: 0, y: 0))
        context.addLine(to: CGPoint(x: 0, y: height / 3))
        context.addLine(to: CGPoint(x: width / 3, y: height / 2))
        context.addLine(to: CGPoint(x: width * 2 / 3, y: height / 4))
        context.addLine(to: CGPoint(x: width, y: height / 3))
        context.addLine(to: CGPoint(x: width, y: 0))
        context.fillPath()
        context.setFillColor(NSColor(hue: 0.11, saturation: 0.8, brightness: 1, alpha: 1).cgColor)
        context.fillEllipse(in: CGRect(x: width * 3 / 4, y: height * 3 / 4 - 60, width: 120, height: 120))
        let image = try XCTUnwrap(context.makeImage())
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-window-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    // MARK: Photo files and thumbnails

    func testSupportedPhotoFilesAreRecognisedWhateverTheCase() {
        for name in ["a.jpg", "a.JPEG", "a.png", "a.PNG", "a.tif", "a.TIFF", "a.jxl"] {
            XCTAssertTrue(PhotoFiles.isSupported(URL(fileURLWithPath: "/tmp/\(name)")), name)
        }
        for name in ["a.gif", "a.pdf", "a.txt", "a", "a.heic.zip"] {
            XCTAssertFalse(PhotoFiles.isSupported(URL(fileURLWithPath: "/tmp/\(name)")), name)
        }
    }

    func testThumbnailIsSmallKeepsTheAspectRatioAndFailsGracefully() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try writeImage(named: "wide.png", in: folder, width: 1200, height: 800)
        let thumbnail = try XCTUnwrap(Thumbnail.make(url: url, maxPixel: 132))
        XCTAssertEqual(max(thumbnail.width, thumbnail.height), 132)
        XCTAssertEqual(Double(thumbnail.width) / Double(thumbnail.height), 1.5, accuracy: 0.05)
        XCTAssertNil(Thumbnail.make(url: folder.appendingPathComponent("missing.png"), maxPixel: 132))
        let notAnImage = folder.appendingPathComponent("x.png")
        try Data("nope".utf8).write(to: notAnImage)
        XCTAssertNil(Thumbnail.make(url: notAnImage, maxPixel: 132))
    }

    func testScaledFallbackKeepsTheAspectRatioAndNeverEnlarges() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try writeImage(named: "big.png", in: folder, width: 1200, height: 800)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let full = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let small = try XCTUnwrap(Thumbnail.scaled(full, maxPixel: 120))
        XCTAssertEqual(small.width, 120)
        XCTAssertEqual(small.height, 80)
        let same = try XCTUnwrap(Thumbnail.scaled(full, maxPixel: 5000))
        XCTAssertEqual(same.width, 1200, "never enlarged")
    }

    func testThumbnailsOfJPEGFilesWithATaggedProfile() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try writeImage(named: "photo.jpg", in: folder, type: .jpeg)
        let thumbnail = try XCTUnwrap(Thumbnail.make(url: url, maxPixel: 132))
        XCTAssertLessThanOrEqual(max(thumbnail.width, thumbnail.height), 132)
    }

    func testAccessIsHeldPerPhotoAndReleased() throws {
        let access = PhotoAccess()
        let a = URL(fileURLWithPath: "/tmp/a.jpg"), b = URL(fileURLWithPath: "/tmp/b.jpg")
        access.retain(a); access.retain(a); access.retain(b)
        XCTAssertEqual(access.count, 2, "retaining twice holds one access")
        access.release(a)
        XCTAssertEqual(access.count, 1)
        access.releaseAll()
        XCTAssertEqual(access.count, 0)
    }

    // MARK: Icon

    func testAppIconIsInThePackagingFolderAndNamedInThePlist() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plist = try XCTUnwrap(NSDictionary(contentsOf: root.appendingPathComponent("Packaging/Info.plist")))
        XCTAssertEqual(plist["CFBundleIconFile"] as? String, "AppIcon")
        let icns = try Data(contentsOf: root.appendingPathComponent("Packaging/AppIcon.icns"))
        XCTAssertEqual(String(decoding: icns.prefix(4), as: UTF8.self), "icns")
        let image = try XCTUnwrap(NSImage(contentsOf: root.appendingPathComponent("Packaging/AppIcon.icns")))
        XCTAssertGreaterThanOrEqual(image.representations.map(\.pixelsWide).max() ?? 0, 1024)
    }

    // MARK: Snapshots (design review; only when SELPHY_SNAPSHOT_DIR is set, i.e. in CI)

    private func snapshot<V: View>(_ view: V, size: CGSize, name: String, dark: Bool = false, wait: TimeInterval = 4,
                                   scrolledToEnd: Bool = false, to folder: URL) throws {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view)
        // The window's title bar and toolbar are part of the design: let SwiftUI install them.
        host.sceneBridgingOptions = [.toolbars, .title]
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false   // ARC owns the window; the default would free it twice
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        let end = Date().addingTimeInterval(wait)
        while Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        host.layoutSubtreeIfNeeded()
        if scrolledToEnd {
            // The end of a page taller than the screen: the largest scroll view scrolled to its bottom.
            func scrollViews(in view: NSView) -> [NSScrollView] {
                (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(scrollViews)
            }
            if let scroll = scrollViews(in: host).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }),
               let document = scroll.documentView {
                let bottom = document.isFlipped ? max(0, document.frame.height - scroll.contentView.bounds.height) : 0
                scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
                scroll.reflectScrolledClipView(scroll.contentView)
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                host.layoutSubtreeIfNeeded()
            }
        }
        // The whole window (frame view: title bar, toolbar and content), else the content alone.
        let frameView = window.contentView?.superview ?? host
        frameView.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent("\(name).png"))
        window.toolbar = nil
        window.contentView = nil
        window.close()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }

    func testRenderWindowSnapshots() throws {
        guard let path = ProcessInfo.processInfo.environment["SELPHY_SNAPSHOT_DIR"] else {
            throw XCTSkip("set SELPHY_SNAPSHOT_DIR to render the window snapshots")
        }
        let out = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let photos = try makeFolder()
        defer { try? FileManager.default.removeItem(at: photos) }
        let files = try [("IMG_0412.png", 0.55), ("IMG_0413.png", 0.08), ("Venezia-tramonto.png", 0.95), ("Ritratto_Anna.png", 0.75)]
            .map { try writeImage(named: $0.0, in: photos, hue: CGFloat($0.1)) }

        let suite = "selphy-snapshots-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.removeObject(forKey: "sidebarVisible")
            Localizer.shared.language = .english
        }
        let settings = AppSettings(defaults: defaults)
        if let profile = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"],
           FileManager.default.fileExists(atPath: profile) {
            try settings.chooseProfile(at: URL(fileURLWithPath: profile))
        }
        // The runner's screen is 1024 points wide: a larger window would be squeezed to it.
        let size = CGSize(width: 1024, height: 660)
        let selection = PhotoSelection()
        func main(_ name: String, photos: [URL] = files, theme: AppTheme, sidebar: Bool = true) throws {
            settings.theme = theme
            UserDefaults.standard.set(sidebar, forKey: "sidebarVisible")
            UserDefaults.standard.set(true, forKey: "inspectorVisible")
            try snapshot(ContentView(initialPhotos: photos).environment(settings).environment(selection), size: size,
                         name: name, dark: theme != .light, wait: photos.isEmpty ? 1 : 5, to: out)
        }

        // How a sidebar column keeps its margins with each way of painting it (design probe).
        for mode in 0..<6 {
            try snapshot(SidebarProbe(mode: mode), size: CGSize(width: 600, height: 260), name: "00-sidebar-probe-\(mode)", dark: true, wait: 1, to: out)
        }

        // The welcome screen: no profile yet, then no photos yet.
        let freshSuite = "selphy-snapshots-fresh-\(UUID().uuidString)"
        let fresh = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: freshSuite)))
        defer { UserDefaults().removePersistentDomain(forName: freshSuite) }
        try snapshot(ContentView().environment(fresh).environment(selection), size: size, name: "01-welcome-grey", dark: true, wait: 1, to: out)
        try main("02-welcome-profile-light", photos: [], theme: .light)
        // The main window in the three themes, the default (neutral grey) first.
        try main("03-photos-grey", theme: .neutralGrey)
        try main("04-photos-light", theme: .light)
        try main("05-photos-dark", theme: .dark)
        try main("06-sidebar-hidden-grey", theme: .neutralGrey, sidebar: false)
        settings.theme = .neutralGrey
        // The settings of the printer's own menu, under the paper: Image Optimize on, off, no answer.
        let printerStates: [(String, AppLanguage, PrinterSettingsReader.State)] = [
            ("on", .english, .read(.init(imageOptimize: true, finish: .satin), printer: "Canon SELPHY CP1500")),
            ("off", .italian, .read(.init(imageOptimize: false, finish: .glossy), printer: "Canon SELPHY CP1500")),
            ("no-answer", .german, .unavailable(.noAnswer)),
        ]
        for (name, language, state) in printerStates {
            settings.language = language
            let reader = PrinterSettingsReader(settings: settings, printers: { ["Canon SELPHY CP1500"] }, ask: { _ in state }, isOnScreen: { true })
            try snapshot(MainInspector(analysis: PreviewAnalysis(), openSettings: {}).themed(.neutralGrey).environment(settings).environment(reader),
                         size: CGSize(width: 280, height: 660), name: "06e-printer-settings-\(name)", dark: true, wait: 1, to: out)
        }
        // The adjustments of a photo (2.3), in every language: the longest names must fit.
        PhotoEdits.shared.set(PhotoAdjustments([.exposure: 3, .contrast: -25, .temperature: 100]), for: files[0])
        let testVersions = TestSheet.versions(.light, around: PhotoAdjustments([.exposure: 3, .contrast: -25, .temperature: 100]))
        PhotoEdits.shared.setTestSheet(TestSheet(kind: .light, versions: testVersions, made: Date(), intent: "", profile: ""), for: files[0])
        let testQueue = PrintQueueModel(store: PrintRecordStore(folder: photos.appendingPathComponent("records")))
        for language in AppLanguage.allCases {
            settings.language = language
            try snapshot(TestSheetView(photo: files[0], adjustments: .none, queue: testQueue, kind: .both) { _ in }.environment(settings),
                         size: CGSize(width: 580, height: 640), name: "06m-test-sheet-\(language.rawValue)", dark: true, wait: language == .english ? 15 : 1, to: out)
            try snapshot(MainInspector(analysis: PreviewAnalysis(), openSettings: {}, photo: files[0], photos: files).themed(.neutralGrey)
                            .environment(settings).environment(testQueue),
                         size: CGSize(width: 280, height: 860), name: "06k-adjustments-\(language.rawValue)", dark: true, wait: 1, to: out)
        }
        settings.language = .english
        try main("06l-adjusted-grey", theme: .neutralGrey)
        try main("06l-adjusted-light", theme: .light)
        settings.theme = .neutralGrey
        PhotoEdits.shared.clearAll()
        UserDefaults.standard.set(true, forKey: "sidebarVisible")
        try snapshot(ContentView(initialPhotos: files, copiesReady: true).environment(settings).environment(selection), size: size,
                     name: "06b-copies-ready-grey", dark: true, wait: 5, to: out)
        UserDefaults.standard.set(false, forKey: "sidebarVisible")
        try snapshot(ContentView(initialPhotos: files, copiesReady: true).environment(settings).environment(selection), size: size,
                     name: "06c-copies-ready-no-sidebar-grey", dark: true, wait: 5, to: out)
        UserDefaults.standard.set(true, forKey: "sidebarVisible")
        try snapshot(PhotoSidebar(photos: files, selection: files[0], states: [files[0]: .ready, files[1]: .outdated],
                                  leftOut: [files[2]], select: { _ in }, remove: { _ in }, clear: {}, add: {}, drop: { _ in false })
                        .environment(\.palette, .neutralGrey).background(ThemePalette.neutralGrey.panelBackground),
                     size: CGSize(width: 240, height: 420), name: "06d-sidebar-alone-grey", dark: true, wait: 2, to: out)
        // Several photos per sheet: every sheet, the photos moved from the list order (one place left empty).
        let arranged = SheetArrangement(places: [files[2], nil, files[0], files[1], files[3], nil], perSheet: 2)
        try snapshot(SheetsLayoutView(arrangement: arranged, listPhotos: files, current: files[1], onChange: { _ in })
                        .environment(settings).background(ThemePalette.middleGrey),
                     size: CGSize(width: 760, height: 560), name: "06f-sheets-arranged", dark: true, wait: 2, to: out)
        // Sheets with their own number of photos (2.2): two, one and four.
        let mixed = SheetArrangement(places: [files[2], files[0], files[1], files[3], nil, nil, nil], perSheet: 2, ownCounts: [nil, 1, 4])
        for language in [AppLanguage.english, .german] {
            settings.language = language
            try snapshot(SheetsLayoutView(arrangement: mixed, listPhotos: files, current: files[1], onChange: { _ in })
                            .environment(settings).background(ThemePalette.middleGrey),
                         size: CGSize(width: 860, height: 560), name: "06i-sheets-mixed-\(language.rawValue)", dark: true, wait: 2, to: out)
        }
        settings.language = .english
        // Panoramic photos (2.4): two in columns, four and three in strips, two with a 3:2 photo as before.
        let wide = try (0..<4).map { index -> URL in
            let photo = try PrintRaster.bitmap(from: try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(files[index] as CFURL, nil)), 0, nil)))
            let lying = photo.width >= photo.height ? photo : PrintRaster.turnedClockwise(photo)
            var strip = PrintRaster.Bitmap(white: lying.width, max(1, lying.width * 10 / 27))
            strip.paste(lying, x: 0, y: (strip.height - lying.height) / 2)
            let url = files[index].deletingLastPathComponent().appendingPathComponent("wide-\(index).png")
            try PrintRecordStore.write(strip, to: url)
            return url
        }
        let shared: [URL] = [wide[0], wide[1], wide[0], wide[1], wide[2], wide[3], wide[2], wide[3], wide[0], wide[1], files[0]]
        let panoramas = SheetArrangement(places: shared.map { Optional($0) }, perSheet: 2, ownCounts: [nil, 4, 3])
        try snapshot(SheetsLayoutView(arrangement: panoramas, listPhotos: wide + [files[0]], current: nil, onChange: { _ in })
                        .environment(settings).background(ThemePalette.middleGrey),
                     size: CGSize(width: 1160, height: 560), name: "06k-sheets-panoramic", dark: true, wait: 2, to: out)
        try snapshot(SheetsLayoutView(arrangement: panoramas, listPhotos: wide + [files[0]], current: nil, onChange: { _ in }, decoration: SheetDecoration(style: .stamp))
                        .environment(settings).background(ThemePalette.middleGrey),
                     size: CGSize(width: 1160, height: 560), name: "06l-sheets-panoramic-stamps", dark: true, wait: 3, to: out)
        // Rounded corners: panoramas, then one, two, three and four ordinary photos.
        try snapshot(SheetsLayoutView(arrangement: panoramas, listPhotos: wide + [files[0]], current: nil, onChange: { _ in }, decoration: SheetDecoration(style: .rounded))
                        .environment(settings).background(ThemePalette.middleGrey),
                     size: CGSize(width: 1160, height: 560), name: "06n-rounded-panoramic", dark: true, wait: 3, to: out)
        let ordinary = SheetArrangement(places: (0..<10).map { Optional(files[$0 % files.count]) }, perSheet: 4, ownCounts: [1, 2, 3, 4])
        try snapshot(SheetsLayoutView(arrangement: ordinary, listPhotos: files, current: nil, onChange: { _ in }, decoration: SheetDecoration(style: .rounded))
                        .environment(settings).background(ThemePalette.middleGrey),
                     size: CGSize(width: 1160, height: 560), name: "06n-rounded", dark: true, wait: 3, to: out)
        for style in [SheetStyle.polaroid, .stampPostmark, .film, .calendar, .holly, .greenGold] {
            let three = SheetArrangement(places: files.prefix(3).map { Optional($0) }, perSheet: 3)
            try snapshot(SheetsLayoutView(arrangement: three, listPhotos: files, current: nil, onChange: { _ in },
                                          decoration: SheetDecoration(style: style, calendarYear: 2027, calendarMonth: 8))
                            .environment(settings).background(ThemePalette.middleGrey),
                         size: CGSize(width: 420, height: 580), name: "06m-three-\(style.rawValue)", dark: true, wait: 2, to: out)
        }
        try snapshot(MainInspector(analysis: PreviewAnalysis(), openSettings: {}, layouts: [.one, .two, .four], hasOwnCounts: true, hasSeveralPhotos: true)
                        .themed(.neutralGrey).environment(settings),
                     size: CGSize(width: 280, height: 760), name: "06j-inspector-mixed", dark: true, wait: 1, to: out)
        // Several photos per sheet: the layout view with the photo on screen in the first place.
        let layoutImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(files[0] as CFURL, nil)), 0, nil))
        for layout in [SheetLayout.two, .three, .four] {
            try snapshot(PostcardLayoutView(image: layoutImage, fit: .fit, layout: layout).environment(settings)
                            .background(ThemePalette.middleGrey),
                         size: CGSize(width: 520, height: 640), name: "06e-sheet-\(layout.rawValue)-photos", dark: true, wait: 1, to: out)
        }
        // One photo with a white margin, taller below: on the sheet (landscape and portrait) and in the inspector.
        var spacing = PrintRaster.Spacing.standard
        spacing.margin = PhotoMargin(millimetres: 10, extraBelow: 8)
        for (name, picture) in [("landscape", layoutImage), ("portrait", try PrintRaster.image(from: PrintRaster.turned(try PrintRaster.bitmap(from: layoutImage))))] {
            try snapshot(PostcardLayoutView(image: picture, fit: .fit, spacing: spacing).environment(settings).background(ThemePalette.middleGrey),
                         size: CGSize(width: 640, height: 560), name: "06g-margin-\(name)", dark: true, wait: 1, to: out)
        }
        settings.photoPlacement = .margin
        settings.photoMarginBelow = 8
        settings.checksWithScanner = true
        try main("06h-margin-grey", theme: .neutralGrey)
        settings.checksWithScanner = false
        settings.photoPlacement = .fit
        settings.language = .italian
        try main("07-photos-it-grey", theme: .neutralGrey)
        try snapshot(SettingsView().environment(settings), size: CGSize(width: 540, height: 680), name: "08-settings-it-grey", dark: true, wait: 1, to: out)
        // The other languages (1.4): the main window in each, and the longest texts (German) in Settings.
        for language in [AppLanguage.german, .french, .spanish] {
            settings.language = language
            try main("07-photos-\(language.rawValue)-grey", theme: .neutralGrey)
        }
        settings.language = .german
        // The owner's scanner profile, whose settings are already noted.
        settings.rememberScannerProfile(bookmark: Data([0]), name: AppSettings.ownersScannerProfile)
        for (tab, name) in [(SettingsView.Tab.colour, "colour"), (.files, "files"), (.general, "general")] {
            try snapshot(SettingsView(tab: tab).environment(settings), size: CGSize(width: 540, height: 680), name: "08-settings-\(name)-de-grey",
                         dark: true, wait: 1, to: out)
        }
        settings.clearScannerProfile()
        settings.language = .english
        // PhotoPrism off (the default), then on.
        for on in [false, true] {
            settings.usePhotoPrism = on
            try snapshot(SettingsView(tab: .server(.photoPrism)).environment(settings), size: CGSize(width: 540, height: 680),
                         name: "09f-settings-photoprism-\(on ? "on" : "off")-grey", dark: true, wait: 1, to: out)
        }
        settings.usePhotoPrism = false
        settings.useImmich = true
        try snapshot(SettingsView(tab: .server(.immich)).environment(settings), size: CGSize(width: 540, height: 680),
                     name: "09g-settings-immich-on-grey", dark: true, wait: 1, to: out)
        settings.useImmich = false
        settings.theme = .light
        try snapshot(SettingsView().environment(settings), size: CGSize(width: 540, height: 680), name: "09-settings-light", wait: 1, to: out)
        settings.theme = .neutralGrey
        try snapshot(SettingsView(tab: .files).environment(settings), size: CGSize(width: 540, height: 680), name: "09b-settings-files-grey", dark: true, wait: 1, to: out)
        try snapshot(SettingsView(tab: .general).environment(settings), size: CGSize(width: 540, height: 680), name: "09c-settings-general-grey", dark: true, wait: 1, to: out)
        // The Software Update window with a new release (no network: the offer is set directly).
        let updates = UpdateChecker(settings: settings, currentVersion: "1.0.1", network: StubNetwork(answers: [:]))
        let notes = "The scanner profile moved to the Colour tab; the app tells you when a new version is out.\n\n### Changed\n- **Scanner profile** in Settings > Colour, next to the printer profile.\n\n### Added\n- **Check for updates**: once a day, with the release notes and a button that downloads the zip."
        let offered = try UpdateCheck.releases(from: ReleaseFixtures.json([ReleaseFixtures.release("1.0.2", body: notes)]))
        updates.present(try XCTUnwrap(UpdateCheck.offer(releases: offered, current: try XCTUnwrap(AppVersion("1.0.1")))))
        try snapshot(UpdateView().environment(settings).environment(updates), size: CGSize(width: 600, height: 560), name: "09d-update-grey", dark: true, wait: 1, to: out)
        settings.language = .italian
        try snapshot(UpdateView().environment(settings).environment(updates), size: CGSize(width: 600, height: 560), name: "09e-update-it-grey", dark: true, wait: 1, to: out)
        settings.language = .english
        settings.theme = .neutralGrey
        UserDefaults.standard.set(true, forKey: "sidebarVisible")
        let statistics = PhotoSelection()
        statistics.photos = files
        statistics.selected = files[0]
        UserDefaults.standard.set(StatisticsTab.summary.rawValue, forKey: "statisticsTab")
        try snapshot(StatisticsView().environment(settings).environment(statistics),
                     size: CGSize(width: 1100, height: 780), name: "10-statistics-grey", dark: true, wait: 8, to: out)
        // The other views of the window, each with the photo beside the plots where they explore it.
        for (tab, name) in [(StatisticsTab.distribution, "10b-statistics-distribution-grey"), (.gamut, "10c-statistics-gamut-grey"),
                            (.allPhotos, "10d-statistics-all-photos-grey")] {
            UserDefaults.standard.set(tab.rawValue, forKey: "statisticsTab")
            try snapshot(StatisticsView().environment(settings).environment(statistics),
                         size: CGSize(width: 1100, height: 780), name: name, dark: true, wait: 6, to: out)
        }
        UserDefaults.standard.set(StatisticsTab.summary.rawValue, forKey: "statisticsTab")
        settings.theme = .light
        try snapshot(StatisticsView().environment(settings).environment(statistics),
                     size: CGSize(width: 1100, height: 780), name: "11-statistics-light", wait: 4, to: out)
        settings.theme = .neutralGrey

        // The print queue and history window, with sheets waiting and printed, and the supplies counted.
        let recordsFolder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: recordsFolder) }
        let records = PrintRecordStore(folder: recordsFolder)
        records.updateSupplies { $0.loadInk(prints: 36); $0.loadPaper(sheets: 18) }
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        let states: [PrintRecord.State] = [.queued, .queued, .printed, .failed]
        for (index, file) in files.enumerated() {
            let photo = try PrintRaster.bitmap(from: try XCTUnwrap(CGImageSourceCreateImageAtIndex(
                try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil)), 0, nil)))
            let sheet = try PrintRaster.render(photo, area: area, fit: .fit)
            let state = states[index]
            let sent: Date? = state == .queued ? nil : Date(timeIntervalSinceNow: Double(-3600 * (index + 1)))
            let entry = try records.add(PrintRecord(
                title: file.deletingPathExtension().lastPathComponent, photos: [file.lastPathComponent],
                intent: RenderingIntent.perceptual.rawValue, blackPointCompensation: true, profile: "ICC-Profile165-CP1500.icc",
                layout: 1, fit: PrintFit.fit.rawValue, printer: "Canon SELPHY CP1500", paper: PrinterSetup.borderlessPostcard,
                area: area, created: sent ?? Date(), state: state == .queued ? .queued : .sent, sent: sent), sheet: sheet)
            if state == .printed { records.markFinished(entry.id, printed: true) }
            if state == .failed { records.markFinished(entry.id, printed: false, problem: "No paper: put paper in the cassette.") }
        }
        let queueModel = PrintQueueModel(store: records)
        // The paper cassette taken out and put back: the question about the sheets, in its own window.
        let reload = PaperReload(settings: settings, store: records)
        reload.note(CPNP.Status(paper: .missing), of: "Canon SELPHY CP1500")
        reload.note(CPNP.Status(paper: .postcard), of: "Canon SELPHY CP1500")
        XCTAssertTrue(reload.isAsking)
        for language in AppLanguage.allCases {
            settings.language = language
            try snapshot(PaperReloadView(reload: reload), size: CGSize(width: 400, height: 210), name: "11f-paper-back-\(language.rawValue)", dark: true, wait: 1, to: out)
        }
        settings.language = .english
        try snapshot(PrintQueueView(model: queueModel).environment(settings), size: CGSize(width: 760, height: 720),
                     name: "11b-print-queue-grey", dark: true, wait: 2, to: out)
        settings.theme = .light
        try snapshot(PrintQueueView(model: queueModel).environment(settings), size: CGSize(width: 760, height: 720),
                     name: "11c-print-queue-light", wait: 2, to: out)
        settings.theme = .neutralGrey
        settings.language = .italian
        try snapshot(PrintQueueView(model: queueModel).environment(settings), size: CGSize(width: 760, height: 720),
                     name: "11d-print-queue-it-grey", dark: true, wait: 2, to: out)
        settings.language = .english

        // The check of a print with the scanner: nothing yet, the areas chosen, measured and compared with an earlier print.
        try snapshot(ScanCheckView(model: ScanCheckModel(store: records)).environment(settings), size: CGSize(width: 1000, height: 640),
                     name: "11e-scan-check-empty", dark: true, wait: 1, to: out)
        if let profile = try settings.readProfile(), let url = BuiltInTestPhotos.url(for: .portraitFlowers), let photo = Thumbnail.make(url: url, maxPixel: 1800) {
            var decoration = SheetDecoration()
            decoration.spacing.margin = PhotoMargin(millimetres: 8, extraBelow: 0)
            let original = try PrintImageView.makeRaster(places: [photo], layout: .one, fit: .fit, position: .centre, decoration: decoration, area: area)
            var sheet = original
            try FrameColours.make(printerICC: profile, intent: .perceptual, blackPointCompensation: true, purpose: .print).convert(&sheet)
            func entry(_ days: Double) -> PrintRecord {
                PrintRecord(title: "Ritratto_Anna", photos: ["Ritratto_Anna.png"], intent: RenderingIntent.perceptual.rawValue, blackPointCompensation: true,
                            profile: "ICC-Profile165-CP1500.icc", layout: 1, fit: PrintFit.fit.rawValue, printer: "Canon SELPHY CP1500",
                            paper: PrinterSetup.borderlessPostcard, area: area, created: Date(timeIntervalSinceNow: -days * 86400), state: .sent,
                            sent: Date(timeIntervalSinceNow: -days * 86400))
            }
            var check = try ScanCheckAnalysis.prepare(sheet, original: original, printerICC: profile)
            var recent = entry(0.2)
            recent.scanCheck = check
            try records.add(recent, sheet: sheet)
            let scanCheck = ScanCheckModel(store: records)
            try snapshot(ScanCheckView(model: scanCheck).environment(settings), size: CGSize(width: 1000, height: 720),
                         name: "11f-scan-check-areas", dark: true, wait: 3, to: out)
            func scanned(_ days: Double, _ shift: Double) -> ScanCheck.Measurement {
                .init(date: Date(timeIntervalSinceNow: -days * 86400), scan: "scan.tif", profile: "scanner.icc",
                      printed: check.areas.enumerated().map { [$1.expected[0] - shift, $1.expected[1] + Double($0 % 3), $1.expected[2] + shift] },
                      whiteMeasured: true, resolution: 300)
            }
            check.measurements = [scanned(60, 1)]
            var old = entry(62)
            old.scanCheck = check
            try records.add(old, sheet: sheet)
            records.addScanMeasurement(scanned(0, 4), to: recent.id)
            for language in [AppLanguage.english, .italian, .german] {
                settings.language = language
                try snapshot(ScanCheckView(model: scanCheck).environment(settings), size: CGSize(width: 1000, height: 720),
                             name: "11g-scan-check-measured-\(language.rawValue)", dark: true, wait: 3, to: out)
            }
            // The report of the same check, page by page, and a ColorChecker to print and printed.
            settings.language = .italian
            let measured = try XCTUnwrap(scanCheck.current), measuredCheck = try XCTUnwrap(measured.scanCheck)
            let latest = try XCTUnwrap(scanCheck.measurements(of: measured).first), earlier = scanCheck.earlier(than: latest, of: measured).first
            func pages(_ report: ScanReport, _ sheet: PrintRaster.Bitmap, _ name: String) throws {
                let document = try XCTUnwrap(PDFDocument(data: try report.pdf(sheet: try PrintRaster.image(from: sheet))))
                for index in 0..<document.pageCount {
                    let picture = try XCTUnwrap(document.page(at: index)).thumbnail(of: CGSize(width: 1190, height: 1684), for: .mediaBox)
                    let png = try XCTUnwrap(picture.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]))
                    try png.write(to: out.appendingPathComponent("\(name)-\(index + 1).png"))
                }
            }
            var noted = latest
            noted.notes = AppSettings.ownersScannerNotes
            try pages(ScanReport(record: measured, check: measuredCheck, measurement: noted, compared: earlier,
                                 change: earlier.map { measuredCheck.change(from: $0.measurement, to: latest) }), sheet, "11h-scan-report-it")
            try snapshot(CheckerPrintView(model: scanCheck, queue: queueModel).environment(settings), size: CGSize(width: 540, height: 400),
                         name: "11i-checker-print-it", dark: true, wait: 1, to: out)
            settings.language = .english
            for reference in [ReferenceSet.default, CheckerSheet.offered(id: "sg-before-2014")] {
                let (chart, chartCheck) = try CheckerSheet.make(reference, printerICC: profile, caption: CheckerSheet.title(reference) + " · SELPHY CP1500 Print")
                var printed = entry(3)
                printed.title = CheckerSheet.title(reference)
                printed.photos = []
                printed.scanCheck = chartCheck
                printed.scanCheck?.measurements = [.init(date: Date(), scan: "scan.tif", profile: "scanner.icc",
                                                        printed: chartCheck.areas.map { [$0.expected[0] - 2, $0.expected[1] + 1, $0.expected[2] + 2] },
                                                        whiteMeasured: true, resolution: 300)]
                try records.add(printed, sheet: chart)
                scanCheck.chosen = printed.id
                try snapshot(ScanCheckView(model: scanCheck, queue: queueModel).environment(settings), size: CGSize(width: 1000, height: 720),
                             name: "11j-checker-\(reference.model.rawValue)", dark: true, wait: 3, to: out)
                if reference.model == .sg140 {
                    try pages(ScanReport(record: printed, check: try XCTUnwrap(printed.scanCheck), measurement: try XCTUnwrap(printed.scanCheck?.measurements.first)),
                              chart, "11k-checker-report")
                }
            }
            settings.language = .english
        }

        // Full-screen view (darktable middle grey), with the indications and thumbnails, then side by side.
        let full = FullScreenModel(photos: files, current: files[0], settings: settings, selection: nil)
        full.autoHidesHUD = false
        full.backingScale = 1
        full.start()
        try snapshot(FullScreenView(model: full).environment(settings), size: CGSize(width: 1280, height: 800),
                     name: "12-fullscreen-compare", dark: true, wait: 8, to: out)
        full.handle(.toggleSideBySide)
        try snapshot(FullScreenView(model: full).environment(settings), size: CGSize(width: 1280, height: 800),
                     name: "13-fullscreen-side-by-side", dark: true, wait: 2, to: out)
        full.stop()

        // The README's screenshots: the dark theme, with the two portraits and the landscape of the
        // validation assistant's test pictures (free licences, see Packaging/TestPhotos/CREDITS.md).
        // Only when asked for (they take about two minutes): "readme_images" in the workflow.
        let examples = ProcessInfo.processInfo.environment["SELPHY_README_IMAGES"] == "1"
            ? [PhotoRole.landscape, .portraitFlowers, .portraitLeaves].compactMap { BuiltInTestPhotos.url(for: $0) } : []
        if examples.count == 3 {
            settings.theme = .dark
            UserDefaults.standard.set(true, forKey: "sidebarVisible")
            UserDefaults.standard.set(true, forKey: "inspectorVisible")
            try snapshot(ContentView(initialPhotos: examples).environment(settings).environment(selection), size: size,
                         name: "readme-1-main-dark", dark: true, wait: 10, to: out)
            let readmeFull = FullScreenModel(photos: examples, current: examples[1], settings: settings, selection: nil)
            readmeFull.autoHidesHUD = false
            readmeFull.backingScale = 1
            readmeFull.start()
            try snapshot(FullScreenView(model: readmeFull).environment(settings), size: CGSize(width: 1280, height: 800),
                         name: "readme-2-fullscreen-compare", dark: true, wait: 10, to: out)
            readmeFull.stop()
            let readmeSheets = SheetArrangement(places: [examples[1], examples[2], examples[0], nil], perSheet: 2)
            try snapshot(SheetsLayoutView(arrangement: readmeSheets, listPhotos: examples, current: examples[0], onChange: { _ in })
                            .environment(settings).background(ThemePalette.middleGrey),
                         size: CGSize(width: 760, height: 560), name: "readme-3-sheets", dark: true, wait: 4, to: out)
            let readmeMixed = SheetArrangement(places: [examples[0], examples[1], examples[2]], perSheet: 1, ownCounts: [nil, 2])
            try snapshot(SheetsLayoutView(arrangement: readmeMixed, listPhotos: examples, current: examples[0], onChange: { _ in })
                            .environment(settings).background(ThemePalette.middleGrey),
                         size: CGSize(width: 760, height: 560), name: "readme-7-sheets-own-number", dark: true, wait: 4, to: out)
            let readmeStatistics = PhotoSelection()
            readmeStatistics.photos = examples
            readmeStatistics.selected = examples[0]
            try snapshot(StatisticsView().environment(settings).environment(readmeStatistics),
                         size: CGSize(width: 1100, height: 780), name: "readme-4-statistics-dark", dark: true, wait: 12, to: out)
            // A photo server in the sidebar: PhotoPrism (1.3) and Immich, stand-in servers whose
            // photos are parts of the same test pictures, some of them marked for printing. In the
            // dark theme like the others, and in the neutral grey one, where these pictures (drawn
            // without the window's own vibrancy) keep the names in the sidebar readable.
            func server(_ library: PhotoServerLibrary, marked: [String], source: SidebarSource, name: String) throws {
                library.connect()
                let loaded = Date().addingTimeInterval(15)
                while Date() < loaded, library.photos.count < ShowcasePhotoPrism.shots.count {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                }
                XCTAssertEqual(library.photos.count, ShowcasePhotoPrism.shots.count, name)
                for uid in marked {
                    if let photo = library.photos.first(where: { $0.uid == uid }) { library.toggleMark(photo) }
                }
                UserDefaults.standard.set(source.rawValue, forKey: "sidebarSource")
                defer { UserDefaults.standard.removeObject(forKey: "sidebarSource") }
                for (theme, suffix) in [(AppTheme.dark, "dark"), (.neutralGrey, "grey")] {
                    settings.theme = theme
                    try snapshot(ContentView().environment(settings).environment(PhotoSelection()).environment(PhotoServers(settings: settings, library)),
                                 size: size, name: "\(name)-\(suffix)", dark: true, wait: 8, to: out)
                }
                settings.theme = .dark
            }
            let photoPrismFolder = try makeFolder(), immichFolder = try makeFolder()
            defer {
                try? FileManager.default.removeItem(at: photoPrismFolder)
                try? FileManager.default.removeItem(at: immichFolder)
            }
            settings.usePhotoPrism = true
            settings.photoPrismAddress = ShowcasePhotoPrism.address
            try server(PhotoServerLibrary(service: .photoPrism, settings: settings, secrets: MemorySecrets(ShowcasePhotoPrism.password),
                                          session: ShowcasePhotoPrism.session(), cacheFolder: photoPrismFolder),
                       marked: ShowcasePhotoPrism.marked, source: .photoPrism, name: "readme-5-photoprism")
            settings.photoPrismAddress = ""
            settings.usePhotoPrism = false
            settings.useImmich = true
            settings.immichAddress = ShowcaseImmich.address
            settings.immichNewestFirst = false
            try server(PhotoServerLibrary(service: .immich, settings: settings, secrets: MemorySecrets(ShowcaseImmich.key),
                                          session: ShowcaseImmich.session(), cacheFolder: immichFolder),
                       marked: ShowcaseImmich.marked, source: .immich, name: "readme-6-immich")
            settings.immichAddress = ""
            settings.useImmich = false
            settings.immichNewestFirst = true
            // The main window in the default theme, with its sidebar readable.
            settings.theme = .neutralGrey
            try snapshot(ContentView(initialPhotos: examples).environment(settings).environment(selection), size: size,
                         name: "readme-1-main-grey", dark: true, wait: 10, to: out)
            settings.theme = .dark
            try ReadmeFrames.render(to: out)
            settings.theme = .neutralGrey
        }

        // The ΔE00 distribution scope (below the fold of the Statistics window), on the four axes.
        if let profilePath = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"] {
            let profile = try Data(contentsOf: URL(fileURLWithPath: profilePath))
            let maps = try PreviewSession().quickAnalysis(sourceURL: files[0], printerICC: profile, intent: .perceptual,
                                                          blackPointCompensation: false).maps
            let scopes = VStack(alignment: .leading, spacing: 14) {
                ForEach(ScopeAxis.allCases) { axis in
                    Text(axis.title).font(.headline)
                    DeltaEScopeView(scope: DeltaEScope.make(maps: maps, axis: axis))
                }
            }
            .padding(16)
            .background(Color(nsColor: .windowBackgroundColor))
            try snapshot(scopes, size: CGSize(width: 900, height: 1260), name: "14-scope-en", wait: 1, to: out)

            // The gamut plots with a hue selected (the photo's most common saturated hue): the slice
            // with the arrows to the print with and without correction, and the photo with the rest dimmed.
            let surface = try XCTUnwrap(GamutSurface.printer(icc: profile))
            let hues = (0..<maps.count).map { maps.intended(at: $0) }.filter { $0.chroma > 15 }.map { Double($0.hue) }.sorted()
            let hue = hues.isEmpty ? 40 : hues[hues.count / 2].rounded()
            var selection = GamutSelection(hue: hue)
            let points = SlicePoint.sample(maps, selection: selection)
            let slice = StatisticsModel.SliceData(printer: HueSlice(surface: surface, hue: hue), sRGB: HueSlice(surface: .sRGB, hue: hue),
                                                  points: points)
            // The photo with the whole hue sector highlighted (the rest dimmed).
            let (mask, share) = GamutSelectionMask.make(maps, selection: selection)
            let highlight = GamutHighlight()
            highlight.selection = selection
            highlight.mask = GamutHighlight.Mask(photo: files[0], image: try XCTUnwrap(mask), share: share, summary: selection.summary)
            GamutHighlight.shared.mask = highlight.mask
            GamutHighlight.shared.isExplained = true
            let photoImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithURL(files[0] as CFURL, nil)), 0, nil))
            let masked = ZStack {
                ImageFit(image: photoImage)
                GamutMaskOverlay(photo: files[0], aspect: CGFloat(photoImage.width) / CGFloat(photoImage.height))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) { GamutSelectionBadge(photo: files[0]) }
            .background(ThemePalette.middleGrey)
            try snapshot(masked, size: CGSize(width: 720, height: 520), name: "14c-gamut-selection-on-photo", dark: true, wait: 1, to: out)
            GamutHighlight.shared.clear()
            GamutHighlight.shared.isExplained = false

            // The gamut section of the Statistics window with a region around the photo's colours of
            // that hue, the arrows to the print with correction (grey theme) and without (light).
            if !points.isEmpty {
                let ls = points.map { Double($0.intended.l) }, cs = points.map { Double($0.intended.chroma) }
                selection.region = GamutSelection.Region(lightness: max(0, ls.min()! - 4)...min(100, ls.max()! + 4),
                                                         chroma: max(0, cs.min()! - 4)...(cs.max()! + 4))
                highlight.selection = selection
                let (regionMask, regionShare) = GamutSelectionMask.make(maps, selection: selection)
                highlight.mask = GamutHighlight.Mask(photo: files[0], image: try XCTUnwrap(regionMask), share: regionShare,
                                                     summary: selection.summary)
            }
            for (shift, theme) in [(PrintShift.corrected, AppTheme.neutralGrey), (.uncorrected, .light)] {
                settings.theme = theme
                // In a scroll view, as in the window: on its own the section's long captions would set
                // the window's minimum height.
                let section = ScrollView {
                    GamutSectionView(outline: surface.outline, points: GamutPoint.sample(maps), slice: slice,
                                     selectedPhoto: files[0], printShift: .constant(shift), highlight: highlight)
                        .padding(16)
                }
                    .background(theme.palette.windowBackground)
                    .themed(theme)
                    .environment(settings)
                try snapshot(section, size: CGSize(width: 900, height: 660), name: "14b-gamut-section-\(shift.rawValue)",
                             dark: theme != .light, wait: 1, to: out)
            }
            settings.theme = .neutralGrey
        }

        // The print validation assistant: introduction and choice of the ColorChecker edition.
        let store = out.appendingPathComponent("validation-session.json")
        try snapshot(ValidationAssistantView(model: ValidationModel(settings: settings, storeURL: store), initialStep: .intro).environment(settings),
                     size: CGSize(width: 1040, height: 760), name: "15-validation-intro-grey", dark: true, wait: 1, to: out)
        try snapshot(ValidationAssistantView(model: ValidationModel(settings: settings, storeURL: store), initialStep: .reference).environment(settings),
                     size: CGSize(width: 1040, height: 900), name: "16-validation-reference-grey", dark: true, wait: 1, to: out)
        // The files to print: what each sheet holds and what it is for.
        let filesStep = ValidationModel(settings: settings, storeURL: store)
        filesStep.useBuiltInPhotos()
        try snapshot(ValidationAssistantView(model: filesStep, initialStep: .files).environment(settings),
                     size: CGSize(width: 1040, height: 1100), name: "16b-validation-files-grey", dark: true, wait: 1, to: out)
        filesStep.makePlan()
        try snapshot(ValidationAssistantView(model: filesStep, initialStep: .files).environment(settings),
                     size: CGSize(width: 1040, height: 760), name: "16c-validation-files-steps-grey", dark: true, wait: 1,
                     scrolledToEnd: true, to: out)
        let printing = ValidationModel(settings: settings, storeURL: store)
        printing.makePlan()
        printing.data.exportedAt = Date()
        if let first = printing.data.plan.first {
            printing.data.printed[first.code] = PrintedSheet(date: Date(), printer: "Canon SELPHY CP1500", paper: PrinterSetup.borderlessPostcard)
        }
        try snapshot(ValidationAssistantView(model: printing, initialStep: .printing).environment(settings),
                     size: CGSize(width: 1040, height: 900), name: "17-validation-printing-grey", dark: true, wait: 1, to: out)
        // All printed, one sheet on another paper: the warning and the sheets to print again.
        for (index, item) in printing.data.plan.enumerated() {
            printing.data.printed[item.code] = PrintedSheet(date: Date(), printer: "Canon SELPHY CP1500",
                                                            paper: index == 2 ? "Postcard" : PrinterSetup.borderlessPostcard)
        }
        printing.reprintSelection = Set(printing.sheetsOffTheMainPaper)
        try snapshot(ValidationAssistantView(model: printing, initialStep: .printing).environment(settings),
                     size: CGSize(width: 1040, height: 760), name: "17b-validation-printed-mixed-grey", dark: true, wait: 1, to: out)
        settings.theme = .light
        try snapshot(ValidationAssistantView(model: ValidationModel(settings: settings, storeURL: store), initialStep: .intro).environment(settings),
                     size: CGSize(width: 1040, height: 760), name: "18-validation-intro-light", wait: 1, to: out)
        settings.theme = .neutralGrey
        for (index, on) in [false, true].enumerated() {
            // The first sheet (printer and pack checked first), then a sheet after another (its code on the back).
            let prompt = SheetPrompt(code: "P0\(index + 1)", position: index + 1, count: 10, imageOptimizeOn: on, changes: on,
                                     firstOfSession: !on, justPrinted: on ? "P01" : nil)
            try snapshot(SheetPromptView(prompt: prompt, print: {}, stop: {}).themed(.neutralGrey).environment(settings)
                            .background(ThemePalette.neutralGrey.windowBackground),
                         size: CGSize(width: 380, height: 560), name: "19-sheet-prompt-\(on ? "on" : "off")", dark: true, wait: 1, to: out)
            // The same with the printer read: set as needed, then still as for the sheet before.
            let reader = PrinterSettingsReader(settings: settings, printers: { ["Canon SELPHY CP1500"] },
                                               ask: { .read(.init(imageOptimize: false, finish: .glossy), printer: $0) }, isOnScreen: { true })
            try snapshot(SheetPromptView(prompt: prompt, print: {}, stop: {}).themed(.neutralGrey).environment(settings).environment(reader)
                            .background(ThemePalette.neutralGrey.windowBackground),
                         size: CGSize(width: 380, height: 600), name: "19b-sheet-prompt-read-\(on ? "on" : "off")", dark: true, wait: 1, to: out)
        }
        try? FileManager.default.removeItem(at: store)

        let written = try FileManager.default.contentsOfDirectory(atPath: out.path).filter { $0.hasSuffix(".png") }
        XCTAssertGreaterThanOrEqual(written.count, 18)
    }
}

/// A bare sidebar painted in five ways: 0 system; 1 hidden list background + background;
/// 2 hidden + background inside the safe area; 3 hidden, nothing; 4 system list + background;
/// 5 system list with an opaque toolbar background.
private struct SidebarProbe: View {
    let mode: Int

    var body: some View {
        NavigationSplitView {
            let grey = ThemePalette.neutralGrey.panelBackground
            let column = VStack(alignment: .leading, spacing: 0) {
                List {
                    Section { Text("Row one"); Text("Row two") } header: { Text("Header \(mode)") }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(mode == 0 || mode == 4 ? .automatic : .hidden)
                Text("footer").padding(.horizontal, 12).padding(.vertical, 6)
            }
            switch mode {
            case 1, 4: column.background(grey)
            case 2: column.background(grey, ignoresSafeAreaEdges: [])
            default: column
            }
        } detail: {
            Text("detail")
        }
        .toolbarBackground(mode == 5 ? Color.gray : Color.clear, for: .windowToolbar)
        .toolbarBackground(mode == 5 ? .visible : .automatic, for: .windowToolbar)
    }
}
